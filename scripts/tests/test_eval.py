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


if __name__ == "__main__":
    unittest.main()
