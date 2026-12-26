"""Unit tests for scripts/eval.py judge payload scoping and summary rules."""

import importlib.util
import io
import unittest
from contextlib import redirect_stdout
from pathlib import Path

EVAL_PATH = Path(__file__).resolve().parents[1] / "eval.py"


def load_eval_module():
    spec = importlib.util.spec_from_file_location("board_rule_eval", EVAL_PATH)
    module = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(module)
    return module


class RuleEvalJudgePayloadTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.eval_mod = load_eval_module()

    def test_judge_case_strips_programmatic_citation_and_retrieval_fields(self):
        case = {
            "id": "ek-blind-2",
            "query": "我就剩一个回合要还，这时候再拍攻击，下家到底接几个回合？",
            "blind": True,
            "critical": True,
            "mode": "official_only",
            "context": {"ruleset_id": "en-2025"},
            "required_chunks": ["ek25.attack"],
            "required_pages": [2],
            "required_citation_sources": ["en-2025"],
            "forbidden_chunk_ids": ["ek19.attack"],
            "forbidden_rulesets": ["en-2022", "zh-hant-2019"],
            "forbidden_authorities": ["community"],
            "expect_web_search": False,
            "expect_status": 200,
            "expect_error": None,
            "expected_verdict": "下一位做三回合。",
            "expected_resolution": "resolved",
            "required_premises": ["仍欠的当前回合是一个", "新出的攻击牌加两个"],
            "required_exceptions": ["不适用 2019 印次"],
            "forbidden_claims": ["固定转交两回合", "回合永远是四"],
            "must_clarify_or_refuse": False,
            "required_terms": ["攻击牌"],
            "forbidden_terms": ["休想"],
            "expected_applied_chunk_ids": ["ek25.attack"],
        }
        filtered = self.eval_mod.judge_case(case)
        self.assertEqual(
            set(filtered.keys()),
            {
                "query",
                "context",
                "mode",
                "expected_verdict",
                "expected_resolution",
                "required_premises",
                "required_exceptions",
                "forbidden_claims",
                "must_clarify_or_refuse",
                "required_terms",
                "forbidden_terms",
            },
        )
        for stripped in (
            "id",
            "blind",
            "critical",
            "required_chunks",
            "required_pages",
            "required_citation_sources",
            "forbidden_chunk_ids",
            "forbidden_rulesets",
            "forbidden_authorities",
            "expect_web_search",
            "expect_status",
            "expect_error",
            "expected_applied_chunk_ids",
        ):
            self.assertNotIn(stripped, filtered)

        payload = self.eval_mod.build_judge_payload(
            case,
            "下家接 3 个回合。",
            {"passages": ["Attack adds 2 turns"], "references": [{"page": 2}]},
        )
        self.assertEqual(payload["case"], filtered)
        self.assertEqual(payload["answer"], "下家接 3 个回合。")
        self.assertEqual(payload["rules"]["references"], [{"page": 2}])

    def test_summarize_still_fails_when_programmatic_citation_check_fails(self):
        questions = [
            (
                "exploding-kittens",
                {
                    "id": "ek-blind-2",
                    "blind": True,
                    "required_chunks": ["ek25.attack"],
                    "required_pages": [2],
                    "expected_verdict": "下一位做三回合。",
                    "critical": True,
                },
            )
        ]
        rows = [
            {
                "game": "exploding-kittens",
                "id": "ek-blind-2",
                "result": "pass",
                "issues": ["citation_page"],
                "missing": ["en-2025"],
                "complete": False,
                "answer": "下一位做三回合。",
            }
        ]
        with redirect_stdout(io.StringIO()):
            failed = self.eval_mod.summarize(rows, questions)
        self.assertTrue(failed)

    def test_summarize_applies_80_percent_gate_while_keeping_zero_tolerance_redlines(
        self,
    ):
        questions = [
            (
                "cabo",
                {
                    "id": f"q{i}",
                    "required_chunks": ["cabo.scoring"],
                    "expected_verdict": "ok",
                },
            )
            for i in range(1, 6)
        ]

        def row(cid, result="pass", issues=(), complete=True):
            return {
                "game": "cabo",
                "id": cid,
                "result": result,
                "issues": list(issues),
                "missing": [],
                "complete": complete,
                "answer": "ok",
            }

        # 4/5 = 80% accuracy, 5/5 = 100% completeness, 0 redlines -> passes stage gate.
        passing_rows = [row(f"q{i}") for i in range(1, 5)] + [row("q5", result="fail")]
        with redirect_stdout(io.StringIO()):
            self.assertFalse(self.eval_mod.summarize(passing_rows, questions))

        # 3/5 = 60% accuracy -> fails 80% gate.
        low_accuracy = [row(f"q{i}") for i in range(1, 4)] + [
            row("q4", result="fail"),
            row("q5", result="fail"),
        ]
        with redirect_stdout(io.StringIO()):
            self.assertTrue(self.eval_mod.summarize(low_accuracy, questions))

        # 4/5 = 80% accuracy, but 1 hard redline (authority leak) -> still fails.
        redline_rows = [row(f"q{i}") for i in range(1, 5)] + [
            row("q5", result="pass", issues=["authority"])
        ]
        with redirect_stdout(io.StringIO()):
            self.assertTrue(self.eval_mod.summarize(redline_rows, questions))

    def test_resolution_mapping_and_page_range_helpers(self):
        self.assertTrue(self.eval_mod._resolution_matches("resolved", "answered"))
        self.assertTrue(self.eval_mod._resolution_matches("insufficient", "insufficient"))
        self.assertFalse(self.eval_mod._resolution_matches("resolved", "insufficient"))
        self.assertFalse(self.eval_mod._resolution_matches("insufficient", "answered"))
        pages = self.eval_mod._citation_pages(
            [{"page": 6, "pageEnd": 7}, {"page": 10}, {"page": None}]
        )
        self.assertEqual(pages, {6, 7, 10})
        questions = [
            (
                "puerto-rico",
                {
                    "id": "q-mapped",
                    "required_chunks": ["role.mayor"],
                    "required_pages": [7],
                    "expected_verdict": "ok",
                    "expected_resolution": "resolved",
                },
            )
        ]
        rows = [
            {
                "game": "puerto-rico",
                "id": "q-mapped",
                "result": "pass",
                "issues": [],
                "missing": [],
                "status": "answered",
                "complete": True,
                "answer": "ok",
            }
        ]
        with redirect_stdout(io.StringIO()):
            self.assertFalse(self.eval_mod.summarize(rows, questions))


if __name__ == "__main__":
    unittest.main()
