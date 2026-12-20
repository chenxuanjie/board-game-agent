"""Tests for the credential-free Dot export/grade contract."""

import importlib.util
import tempfile
import unittest
from pathlib import Path


def load(name):
    path = Path(__file__).resolve().parents[1] / f"{name}.py"
    spec = importlib.util.spec_from_file_location(name, path)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


dot = load("eval_dot")
live = load("eval")


class DotEvalTests(unittest.TestCase):
    def setUp(self):
        self.key = ("duel", "q")
        self.case = {
            "id": "q",
            "query": "问题",
            "context": {"ruleset_id": "print"},
            "expected_verdict": "这是私有答案",
            "required_pages": [7],
            "required_chunks": ["rule"],
            "required_citation_sources": ["rulebook"],
            "expected_applied_chunk_ids": ["rule"],
        }
        self.cases = {self.key: self.case}
        self.evidence = {
            **dot.public_question(self.key, self.case),
            "status": 200,
            "retrieval_options": {
                "edition_id": "duel",
                "publication_revision": 1,
                "answer_mode": "official_only",
                "ruleset_id": "print",
            },
            "evidence": {
                "groups": [],
                "community_matches": [],
                "official_matches": [
                    {"chunkId": "rule", "evidenceId": "E01", "content": "规则"}
                ],
                "citations": [
                    {
                        "evidenceId": "E01",
                        "page": 7,
                        "sourceAuthority": "official",
                        "sourceId": "rulebook",
                        "rulesetId": "print",
                    }
                ],
            },
        }
        self.packet = {
            "schema_version": 1,
            "profile": dot.PROFILE,
            "publication_revision": 1,
            "questions_digest": dot.question_packet(self.cases)["questions_digest"],
            "corpus_digest": "f" * 64,
            "cases": [self.evidence],
        }
        self.fingerprint = dot.digest(self.packet)
        self.packet["evidence_digest"] = self.fingerprint
        self.answer = {
            "game": "duel",
            "id": "q",
            "answer": "答案",
            "status": "resolved",
            "citations": ["E01"],
        }
        self.answer_packet = {
            "evidence_digest": self.fingerprint,
            "cases": [self.answer],
        }
        self.answers_digest = dot.digest(self.answer_packet)
        self.judge = {
            "evidence_digest": self.fingerprint,
            "answers_digest": self.answers_digest,
            "cases": [{"game": "duel", "id": "q", "result": "pass", "reason": "正确"}],
        }

    def save(self, directory, name, data):
        path = Path(directory) / name
        dot.write(path, data)
        return path

    def test_separate_question_and_judgment_packets(self):
        self.assertNotIn(
            "expected_verdict", dot.question_packet(self.cases)["questions"][0]
        )
        payload = dot.judgment_input(
            self.cases,
            {self.key: self.evidence},
            {self.key: self.answer},
            self.fingerprint,
            self.answers_digest,
            live.build_judge_payload,
        )
        self.assertEqual(
            payload["cases"][0]["case"]["expected_verdict"], "这是私有答案"
        )
        self.assertNotIn("required_pages", payload["cases"][0]["case"])

    def test_binds_and_checks_real_refs(self):
        with tempfile.TemporaryDirectory() as directory:
            fp, evidence = dot.bound_packet(
                self.save(directory, "evidence", self.packet), self.cases
            )
            ap, answers = dot.bound_answers(
                self.save(directory, "answers", self.answer_packet), fp, evidence
            )
        rows = dot.grade(self.cases, evidence, answers, self.judge, fp, ap)
        self.assertTrue(rows[0]["complete"])
        self.assertEqual(rows[0]["missing"], [])
        self.assertEqual(rows[0]["issues"], [])
        self.assertEqual(rows[0]["profile"], "dot_only")

    def test_rejects_unknown_duplicate_and_missing_citations_or_cases(self):
        with tempfile.TemporaryDirectory() as directory:
            for i, rows in enumerate(
                (
                    [{**self.answer, "citations": ["E99"]}],
                    [{**self.answer, "citations": ["E01", "E01"]}],
                    [self.answer, self.answer],
                    [{**self.answer, "game": "other"}],
                    [],
                )
            ):
                with self.subTest(i=i), self.assertRaises(ValueError):
                    dot.bound_answers(
                        self.save(
                            directory,
                            f"answers{i}",
                            {**self.answer_packet, "cases": rows},
                        ),
                        self.fingerprint,
                        {self.key: self.evidence},
                    )
        with self.assertRaises(ValueError):
            dot.grade(
                self.cases,
                {self.key: self.evidence},
                {self.key: self.answer},
                {**self.judge, "answers_digest": "wrong"},
                self.fingerprint,
                self.answers_digest,
            )

    def test_missing_source_and_no_citation_cannot_be_judged_away(self):
        e = self.evidence
        e["evidence"]["citations"][0].pop("sourceId")
        rows = dot.grade(
            self.cases,
            {self.key: e},
            {self.key: self.answer},
            self.judge,
            self.fingerprint,
            self.answers_digest,
        )
        self.assertEqual(rows[0]["missing"], ["rulebook"])
        a = {**self.answer, "citations": []}
        rows = dot.grade(
            self.cases,
            {self.key: e},
            {self.key: a},
            self.judge,
            self.fingerprint,
            self.answers_digest,
        )
        self.assertIn("no_citation", rows[0]["issues"])
        self.assertIn("citation_page", rows[0]["issues"])

    def test_tampered_evidence_fails_digest(self):
        self.evidence["status"] = 404
        with (
            tempfile.TemporaryDirectory() as directory,
            self.assertRaisesRegex(ValueError, "digest"),
        ):
            dot.bound_packet(self.save(directory, "evidence", self.packet), self.cases)


if __name__ == "__main__":
    unittest.main()
