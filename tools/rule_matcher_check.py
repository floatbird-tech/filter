#!/usr/bin/env python3
"""Linux-runnable behavioural guard for filter's rule matcher.

filter is a native macOS app, so the real `RuleMatcher.swift` can only be
*compiled* on a Mac (or the macOS CI runner). But the matcher is pure
data-in/data-out logic with the embedding model hidden behind the `Embedder`
protocol, so its *behaviour* can be checked anywhere. This is a faithful port of
`RuleMatcher` + `TextNormalize` + the models, plus a 1:1 port of every case in
`Tests/filterTests/RuleMatcherTests.swift` (including the deterministic fake
embedder).

It exists so the matcher's behavioural contract — scaffolding stripping, salient
term extraction and weighting, the keyword pre-pass, the semantic threshold, and
highest-score-wins across rules — has a regression guard that runs on the
floatbird Linux VM and in CI, independent of the Swift compile. A Swift build
checks syntax; this checks behaviour.

If you change RuleMatcher.swift, TextNormalize.swift or Rule.swift, mirror the
change here (and vice versa). Run:  python3 filter/tools/rule_matcher_check.py
(exit 0 = all pass)
"""

from __future__ import annotations

import math
import re
import sys
from dataclasses import dataclass, field


# ---------------------------------------------------------------------------
# Port of TextNormalize.swift
# ---------------------------------------------------------------------------

SCAFFOLDING = {
    "notify", "tell", "alert", "let", "know", "me", "if", "when", "whenever",
    "get", "got", "receive", "received", "there", "is", "are", "any", "some",
    "i", "my", "a", "an", "the", "to", "of", "for", "about", "regarding",
    "on", "in", "with", "from", "by", "and", "or", "that", "this", "it",
    "anything", "something", "please", "want", "wanna", "would", "like",
    "email", "emails", "mail", "message", "messages", "msg", "dm", "dms",
    "notification", "notifications", "ping", "pinged", "text", "texts",
    "chat", "thread", "reply", "replies", "comment", "comments", "mention",
    "mentioned", "mentions", "post", "posts", "anyone", "someone",
}


def normalized(text: str) -> str:
    lowered = text.lower()
    folded = "".join(c if c.isalnum() else " " for c in lowered)
    return " ".join(folded.split())


def tokens(text: str) -> list[str]:
    return [t for t in normalized(text).split(" ") if len(t) >= 2]


def token_set(text: str) -> set[str]:
    return set(tokens(text))


@dataclass(frozen=True)
class SalientTerm:
    term: str
    weight: float


def salient_terms(rule_text: str) -> list[SalientTerm]:
    # Split into words keeping only letters/digits, remembering casing.
    words = re.findall(r"[A-Za-z0-9]+", rule_text)

    terms: list[SalientTerm] = []
    seen: set[str] = set()
    i = 0
    while i < len(words):
        word = words[i]
        lower = word.lower()
        is_proper = len(word) >= 2 and word[0].isupper()

        if is_proper:
            phrase = [word]
            j = i + 1
            while j < len(words) and len(words[j]) >= 2 and words[j][0].isupper():
                phrase.append(words[j])
                j += 1
            kept = [w for w in phrase if w.lower() not in SCAFFOLDING]
            if kept:
                joined = " ".join(kept).lower()
                weight = 1.0 if len(kept) >= 2 else 0.85
                if joined not in seen:
                    seen.add(joined)
                    terms.append(SalientTerm(joined, weight))
            i = j
            continue

        if len(lower) >= 3 and lower not in SCAFFOLDING:
            if lower not in seen:
                seen.add(lower)
                terms.append(SalientTerm(lower, 0.6))
        i += 1
    return terms


# ---------------------------------------------------------------------------
# Port of Models/Rule.swift
# ---------------------------------------------------------------------------

@dataclass
class IncomingNotification:
    id: str
    app_name: str
    title: str = ""
    subtitle: str = ""
    body: str = ""
    bundle_id: str = ""

    @property
    def match_text(self) -> str:
        return ". ".join(p for p in [self.app_name, self.title, self.subtitle, self.body] if p)


@dataclass
class FilterRule:
    text: str
    enabled: bool = True


KEYWORD_FLOOR = 0.75
SEMANTIC_THRESHOLD = 0.45


@dataclass
class MatchResult:
    rule_text: str | None
    score: float
    method: str       # "keyword" | "semantic" | "none"
    matched_terms: list[str] = field(default_factory=list)

    @property
    def is_match(self) -> bool:
        return self.method != "none"


NO_MATCH = MatchResult(None, 0.0, "none", [])


# ---------------------------------------------------------------------------
# Port of RuleMatcher.swift
# ---------------------------------------------------------------------------

def cosine(a: list[float], b: list[float]) -> float:
    if len(a) != len(b) or not a:
        return 0.0
    dot = sum(x * y for x, y in zip(a, b))
    na = sum(x * x for x in a)
    nb = sum(y * y for y in b)
    if na <= 0 or nb <= 0:
        return 0.0
    return dot / (math.sqrt(na) * math.sqrt(nb))


def keyword_score(rule: str, note_tokens: set[str], note_normalized: str) -> tuple[float, list[str]]:
    matched: list[tuple[str, float]] = []
    for s in salient_terms(rule):
        if " " in s.term:
            hit = (" " + s.term + " ") in (" " + note_normalized + " ")
        else:
            hit = s.term in note_tokens
        if hit:
            matched.append((s.term, s.weight))
    if not matched:
        return 0.0, []
    top = max(w for _, w in matched)
    bonus = 0.1 if len(matched) > 1 else 0.0
    score = min(1.0, max(KEYWORD_FLOOR, top) + bonus)
    return score, [t for t, _ in matched]


def classify(note, rules, embedder=None, semantic_threshold=SEMANTIC_THRESHOLD) -> MatchResult:
    note_text = note.match_text
    note_tokens = token_set(note_text)
    note_normalized = normalized(note_text)
    note_vector = embedder.vector(note_text) if embedder else None

    best = NO_MATCH
    for rule in rules:
        if not rule.enabled:
            continue
        trimmed = rule.text.strip()
        if not trimmed:
            continue

        kw_score, terms = keyword_score(trimmed, note_tokens, note_normalized)

        sem_score = 0.0
        if note_vector is not None and embedder:
            rule_vector = embedder.vector(trimmed)
            if rule_vector is not None:
                sem_score = max(0.0, cosine(note_vector, rule_vector))

        kw_hit = kw_score > 0
        sem_hit = sem_score >= semantic_threshold
        if not (kw_hit or sem_hit):
            continue

        if kw_score >= sem_score:
            score, method = kw_score, "keyword"
        else:
            score, method = sem_score, "semantic"

        if score > best.score:
            best = MatchResult(trimmed, score, method, terms)
    return best


# ---------------------------------------------------------------------------
# Port of the test fake embedder
# ---------------------------------------------------------------------------

class FakeEmbedder:
    ALIAS = {
        "azure": "cloud", "aws": "cloud", "cloud": "cloud",
        "postgres": "db", "postgresql": "db", "database": "db", "db": "db",
        "down": "outage", "outage": "outage", "unavailable": "outage",
        "broken": "outage", "failing": "outage", "problem": "outage",
        "problems": "outage", "issue": "outage", "issues": "outage",
        "slack": "slack", "mention": "mention", "mentioned": "mention",
        "reply": "mention", "replied": "mention",
        "invoice": "billing", "payment": "billing", "billing": "billing",
        "ford": "ford", "motor": "ford",
    }
    CONCEPTS = sorted(set(ALIAS.values()))

    def vector(self, text: str):
        toks = tokens(text)
        if not toks:
            return None
        v = [0.0] * len(self.CONCEPTS)
        any_hit = False
        for t in toks:
            concept = self.ALIAS.get(t)
            if concept is None:
                continue
            v[self.CONCEPTS.index(concept)] += 1
            any_hit = True
        return v if any_hit else None


# ---------------------------------------------------------------------------
# 1:1 port of RuleMatcherTests
# ---------------------------------------------------------------------------

PASS = 0
FAIL = 0


def check(cond: bool, msg: str) -> None:
    global PASS, FAIL
    if cond:
        PASS += 1
    else:
        FAIL += 1
        print(f"  FAIL: {msg}")


def note(app="Mail", title="", subtitle="", body=""):
    return IncomingNotification(id="n1", app_name=app, title=title, subtitle=subtitle, body=body)


def run() -> None:
    # testProperNounPhraseMatchesLiterally
    r = classify(note(app="Slack", title="#general", body="New filing from Ford Motor Company today"),
                 [FilterRule("messages about Ford Motor Company")])
    check(r.is_match and r.method == "keyword" and "ford motor company" in r.matched_terms
          and r.score >= KEYWORD_FLOOR, "proper-noun phrase matches literally")

    # testKeywordWorksWithNoEmbedder
    r = classify(note(app="Azure", title="Alert", body="Postgres flexible server restarted"),
                 [FilterRule("anything from Azure about the postgres database")], embedder=None)
    check(r.is_match and r.method == "keyword", "keyword works with no embedder")

    # testScaffoldingIsStrippedFromKeywords
    words = [t.term for t in salient_terms("notify me if I get an email about Ford")]
    check(words == ["ford"], f"scaffolding stripped, got {words}")

    # testNoMatchOnUnrelatedNotification
    r = classify(note(app="Calendar", title="Lunch", body="Reminder: lunch with Sam"),
                 [FilterRule("messages about Ford Motor Company")], embedder=FakeEmbedder())
    check(not r.is_match and r.method == "none", "no match on unrelated notification")

    # testDisabledRuleIsIgnored
    r = classify(note(body="Ford Motor Company quarterly results"),
                 [FilterRule("messages about Ford Motor Company", enabled=False)])
    check(not r.is_match, "disabled rule ignored")

    # testEmptyRuleIsSkipped
    r = classify(note(body="anything"), [FilterRule("   ")])
    check(not r.is_match, "empty rule skipped")

    # testSemanticCatchesParaphraseWithNoSharedWords
    r = classify(note(app="PagerDuty", title="Incident", body="Postgres cluster is unavailable"),
                 [FilterRule("production database problems")], embedder=FakeEmbedder())
    check(r.is_match and r.method == "semantic" and r.score >= SEMANTIC_THRESHOLD,
          f"semantic catches paraphrase (got method={r.method}, score={r.score:.3f})")

    # testSemanticRejectsUnrelatedMeaning
    r = classify(note(app="Photos", title="Memories", body="Your trip to the coast last summer"),
                 [FilterRule("production database problems")], embedder=FakeEmbedder())
    check(not r.is_match, "semantic rejects unrelated meaning")

    # testHighestScoringRuleWins
    r = classify(note(app="News", title="Markets", body="Ford shares climb after the database upgrade"),
                 [FilterRule("database problems"), FilterRule("anything mentioning Ford")],
                 embedder=FakeEmbedder())
    check(r.is_match and r.method == "keyword" and r.rule_text == "anything mentioning Ford",
          "highest-scoring rule wins")

    # testCosine
    check(abs(cosine([1, 0], [1, 0]) - 1) < 1e-9, "cosine identical")
    check(abs(cosine([1, 0], [0, 1]) - 0) < 1e-9, "cosine orthogonal")
    check(abs(cosine([1, 1], [1, 1]) - 1) < 1e-9, "cosine parallel")
    check(abs(cosine([], []) - 0) < 1e-9, "cosine empty")
    check(abs(cosine([1, 2], [1, 2, 3]) - 0) < 1e-9, "cosine mismatched length")

    print(f"\n{PASS} passed, {FAIL} failed")
    sys.exit(1 if FAIL else 0)


if __name__ == "__main__":
    run()
