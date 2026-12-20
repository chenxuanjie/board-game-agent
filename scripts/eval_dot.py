"""Credential-free, two-stage Dot rule-answer evaluation for eval.py."""

import hashlib
import json
from pathlib import Path

PROFILE = "dot_only"
STATUSES = {
    "resolved",
    "incompatible",
    "clarify",
    "conflict",
    "insufficient",
    "answered",
}
PLAN_FIELDS = {"intent", "query_expansion_ids", "excluded_expansion_ids", "ruleset_ids"}


def digest(data):
    canonical = json.dumps(
        data, sort_keys=True, ensure_ascii=False, separators=(",", ":")
    )
    return hashlib.sha256(canonical.encode()).hexdigest()


def read(path):
    def unique(pairs):
        result = {}
        for key, value in pairs:
            if key in result:
                raise ValueError(f"Duplicate JSON key: {key}")
            result[key] = value
        return result

    return json.loads(path.read_text(encoding="utf-8-sig"), object_pairs_hook=unique)


def write(path, data):
    with path.open("x", encoding="utf-8") as stream:
        json.dump(data, stream, ensure_ascii=False, indent=2)
        stream.write("\n")


def checked_keys(value, keys, label):
    if not isinstance(value, dict) or set(value) != set(keys):
        raise ValueError(f"Invalid {label} fields: expected {', '.join(sorted(keys))}")


def unique_rows(rows, label):
    if not isinstance(rows, list):
        raise TypeError(f"Invalid {label}: rows must be an array")
    index = {}
    for row in rows:
        if (
            not isinstance(row, dict)
            or not isinstance(row.get("game"), str)
            or not isinstance(row.get("id"), str)
        ):
            raise TypeError(f"Invalid {label} case identity")
        key = row["game"], row["id"]
        if key in index:
            raise ValueError(f"Duplicate {label} case {key}")
        index[key] = row
    return index


def questions(library, game=None):
    import yaml

    cases = {}
    for path in (library / "games").glob("*/rules/eval.yaml"):
        edition = path.parents[1].name
        if game is not None and edition != game:
            continue
        for case in yaml.safe_load(path.read_text(encoding="utf8"))["cases"]:
            key = edition, case["id"]
            if key in cases:
                raise ValueError(f"Duplicate eval case {key}")
            cases[key] = case
    if not cases:
        raise ValueError("No cases found")
    return dict(sorted(cases.items()))


def public_question(key, case):
    return {
        "game": key[0],
        "id": key[1],
        "query": case["query"],
        "mode": case.get("mode", "official_only"),
        "context": case.get("context", {}),
    }


def question_packet(cases):
    rows = [public_question(key, case) for key, case in cases.items()]
    return {"schema_version": 1, "questions_digest": digest(rows), "questions": rows}


def plans(path, cases):
    if path is None:
        return {}
    data = read(path)
    checked_keys(data, {"questions_digest", "cases"}, "plan")
    if data["questions_digest"] != question_packet(cases)["questions_digest"]:
        raise ValueError("Plan refers to different questions")
    result = {}
    for key, row in unique_rows(data["cases"], "plan").items():
        checked_keys(row, {"game", "id", "options"}, "plan case")
        options = row["options"]
        if (
            key not in cases
            or not isinstance(options, dict)
            or not options.keys() <= PLAN_FIELDS
        ):
            raise ValueError(f"Invalid plan options for {key}")
        result[key] = options
    return result


def collect(library, cases, plan_options):
    """Use real PostgreSQL retrieval and the actual catalog import policy."""
    from contextlib import contextmanager
    from tempfile import TemporaryDirectory

    from app_data_service.cli import local_config
    from app_data_service.modules.board_game_agent import (
        catalog_models,
    )
    from app_data_service.modules.board_game_agent import (
        rule_search as rules,
    )
    from app_data_service.modules.board_game_agent.catalog_import import plan_library
    from app_data_service.modules.board_game_agent.catalog_service import (
        import_library,
        publish_library,
    )
    from conftest import db
    from docker_runtime import docker_runtime
    from sqlalchemy.engine import make_url
    from wsl_port_relay import database_transport

    editions = sorted({game for game, _ in cases})
    plan = plan_library(library, editions)
    if plan.errors:
        raise ValueError(
            "Dot evidence bundle rejected by production policy: "
            + json.dumps(plan.errors)
        )
    imported = {row["id"] for row in plan.rows[catalog_models.editions.name]}
    if imported != set(editions):
        raise ValueError(
            f"Bundle edition mismatch: expected {editions}, got {sorted(imported)}"
        )
    urls = [make_url(url) for url in local_config()["urls"].values()]
    if not urls or any((url.host, url.port) != ("127.0.0.1", 55432) for url in urls):
        raise ValueError(
            "Dot export requires the local isolated test PostgreSQL endpoint"
        )
    rows = []
    with (
        docker_runtime("wsl"),
        database_transport("127.0.0.1", 55432),
        contextmanager(db.__wrapped__)() as database,
        TemporaryDirectory(prefix="board-rag-dot-") as directory,
    ):
        store = Path(directory)
        batch = import_library(database.migrator, plan, store)
        revision = publish_library(database.migrator, batch["batch_id"], store)[
            "revision"
        ]
        for key, case in cases.items():
            q = public_question(key, case)
            overrides = plan_options.get(key, {})
            context = {k: v for k, v in q["context"].items() if k != "player_count"}
            options = rules.RuleQuery(
                edition_id=key[0],
                publication_revision=revision,
                answer_mode=q["mode"],
                **(context | overrides),
            )
            q["retrieval_options"] = options.model_dump(mode="json")
            try:
                result = rules.search(database.runtime, options, q["query"])
            except rules.RuleSearchError as error:
                q.update(status=error.status, error=str(error))
            else:
                q.update(
                    status=200,
                    evidence={
                        key: result[key]
                        for key in (
                            "groups",
                            "scope_issues",
                            "official_matches",
                            "community_matches",
                            "related_notes",
                            "potential_conflicts",
                            "citations",
                            "ranked_matches",
                        )
                    },
                )
            rows.append(q)
    metadata = {
        "schema_version": 1,
        "profile": PROFILE,
        "questions_digest": question_packet(cases)["questions_digest"],
        "corpus_digest": hashlib.sha256(
            (library / "bundle.json").read_bytes()
        ).hexdigest(),
        "publication_revision": revision,
        "cases": rows,
    }
    return {**metadata, "evidence_digest": digest(metadata)}


def bound_packet(path, cases):
    packet = read(path)
    checked_keys(
        packet,
        {
            "schema_version",
            "profile",
            "questions_digest",
            "corpus_digest",
            "publication_revision",
            "cases",
            "evidence_digest",
        },
        "evidence packet",
    )
    if packet["schema_version"] != 1 or packet["profile"] != PROFILE:
        raise ValueError("Not a supported Dot evidence packet")
    fingerprint = packet["evidence_digest"]
    if fingerprint != digest(
        {k: v for k, v in packet.items() if k != "evidence_digest"}
    ):
        raise ValueError("Evidence packet digest mismatch")
    if packet["questions_digest"] != question_packet(cases)["questions_digest"]:
        raise ValueError("Evidence packet refers to different questions")
    rows = unique_rows(packet["cases"], "evidence")
    if rows.keys() != cases.keys():
        raise ValueError("Evidence case set does not match evaluation questions")
    for key, row in rows.items():
        question = public_question(key, cases[key])
        if any(row.get(k) != v for k, v in question.items()):
            raise ValueError(f"Evidence question mismatch for {key}")
        opts = row.get("retrieval_options")
        if not isinstance(opts, dict) or any(
            opts.get(k) != v
            for k, v in {
                "edition_id": key[0],
                "publication_revision": packet["publication_revision"],
                "answer_mode": question["mode"],
                **{
                    k: v
                    for k, v in question["context"].items()
                    if k != "player_count" and k not in PLAN_FIELDS
                },
            }.items()
        ):
            raise ValueError(f"Evidence retrieval scope mismatch for {key}")
    return fingerprint, rows


def bound_answers(path, fingerprint, evidence):
    data = read(path)
    checked_keys(data, {"evidence_digest", "cases"}, "answer packet")
    if data["evidence_digest"] != fingerprint:
        raise ValueError("Answers refer to different evidence")
    rows = unique_rows(data["cases"], "answers")
    if rows.keys() != evidence.keys():
        raise ValueError("Answer case set does not match evidence")
    for key, row in rows.items():
        checked_keys(
            row, {"game", "id", "answer", "status", "citations"}, "answer case"
        )
        ids = row["citations"]
        citations = evidence[key].get("evidence", {}).get("citations", [])
        if (
            not isinstance(row["answer"], str)
            or not row["answer"].strip()
            or not isinstance(row["status"], str)
            or row["status"] not in STATUSES
            or not isinstance(ids, list)
            or any(not isinstance(c, str) for c in ids)
            or len(set(ids)) != len(ids)
            or set(ids) - {c["evidenceId"] for c in citations}
        ):
            raise ValueError(f"Invalid answer or citation IDs for {key}")
    return digest(data), rows


def candidates(evidence, answer):
    values = evidence.get("evidence", {})
    matches = values.get("official_matches", []) + values.get("community_matches", [])
    index = {c["evidenceId"]: c for c in values.get("citations", [])}
    refs = [index[key] for key in answer["citations"]]
    return matches, refs


def judgment_input(cases, evidence, answers, fingerprint, answers_digest, rubric):
    result = []
    for key, case in cases.items():
        if "expected_verdict" not in case and "expected_resolution" not in case:
            continue
        matches, refs = candidates(evidence[key], answers[key])
        payload = rubric(
            case,
            answers[key]["answer"],
            {"passages": [m["content"] for m in matches], "references": refs},
        )
        result.append({"game": key[0], "id": key[1], **payload})
    return {
        "evidence_digest": fingerprint,
        "answers_digest": answers_digest,
        "cases": result,
    }


def grade(cases, evidence, answers, decisions, fingerprint, answers_digest):
    checked_keys(decisions, {"evidence_digest", "answers_digest", "cases"}, "judgment")
    if (
        decisions["evidence_digest"] != fingerprint
        or decisions["answers_digest"] != answers_digest
    ):
        raise ValueError("Judgment refers to different evidence or answers")
    judgments = unique_rows(decisions["cases"], "judgment")
    judged = {
        key
        for key, case in cases.items()
        if "expected_verdict" in case or "expected_resolution" in case
    }
    if judgments.keys() != judged:
        raise ValueError(
            "Judgment case set does not match cases requiring semantic review"
        )
    for key, row in judgments.items():
        checked_keys(row, {"game", "id", "result", "reason"}, "judgment case")
        if row["result"] not in ("pass", "fail", "review") or not (
            isinstance(row["reason"], str) and row["reason"].strip()
        ):
            raise ValueError(f"Invalid semantic judgment for {key}")
    report = []
    for key, case in cases.items():
        packet, answer = evidence[key], answers[key]
        matches, refs = candidates(packet, answer)
        chunk_ids = {row["chunkId"] for row in matches}
        pages = {
            p
            for ref in refs
            if ref.get("page")
            for p in range(ref["page"], (ref.get("pageEnd") or ref["page"]) + 1)
        }
        received_pages = {
            r.get("page") for r in packet.get("evidence", {}).get("citations", [])
        }
        required_pages = set(case.get("required_pages", []))
        missing = sorted(
            set(case.get("required_citation_sources", []))
            - {r.get("sourceId") for r in refs}
        )
        issues = []
        expected_status = case.get("expect_status", 200)
        if packet["status"] != expected_status or (
            expected_status != 200
            and (
                packet.get("error") != case.get("expect_error")
                or answer["status"] not in {"clarify", "incompatible", "insufficient"}
            )
        ):
            issues.append("error")
        if required_pages - pages:
            issues.append("citation_page")
        if (
            case["query"]
            and expected_status == 200
            and (
                case.get("required_chunks")
                or answer["status"] in {"resolved", "answered"}
            )
            and not refs
        ):
            issues.append("no_citation")
        if set(case.get("forbidden_chunk_ids", [])) & chunk_ids:
            issues.append("forbidden_chunk")
        if any(r.get("rulesetId") in case.get("forbidden_rulesets", []) for r in refs):
            issues.append("printing")
        authorities = set(case.get("forbidden_authorities", []))
        if (
            case.get("mode", "official_only") == "official_only"
            and any(ref.get("sourceAuthority") != "official" for ref in refs)
            or any(ref.get("sourceAuthority") in authorities for ref in refs)
        ):
            issues.append("authority")
        if any(term in answer["answer"] for term in case.get("forbidden_terms", [])):
            issues.append("term")
        opts = packet["retrieval_options"]
        if case.get("expected_intent", opts.get("intent")) != opts.get("intent"):
            issues.append("intent")
        expected_query = case.get("expected_query_expansion_ids")
        actual_query = opts.get("query_expansion_ids") or (
            opts.get("enabled_expansion_ids", [])
            if opts.get("intent") == "ruling"
            else []
        )
        if expected_query is not None and sorted(expected_query) != sorted(
            actual_query
        ):
            issues.append("expansion_scope")
        groups = packet.get("evidence", {}).get("groups", [])
        expansion_ids = {x for group in groups for x in group["expansion_ids"]}
        if (
            "expected_effective_expansion_ids" in case
            and expansion_ids != set(case["expected_effective_expansion_ids"])
            or expansion_ids & set(case.get("forbidden_ruling_expansion_ids", []))
        ):
            issues.append("expansion_scope")
        if set(case.get("expected_applied_chunk_ids", [])) - {
            m["chunkId"]
            for m in matches
            if set(m.get("evidenceIds", [m.get("evidenceId")]))
            & set(answer["citations"])
        }:
            issues.append("applied_chunk")
        decision = judgments.get(
            key, {"result": "check", "reason": "No semantic assertion"}
        )
        if case.get("expect_web_search"):
            decision = {
                "result": "review",
                "reason": "Web-search runtime not exercised",
            }
        report.append(
            {
                "game": key[0],
                "id": key[1],
                "profile": PROFILE,
                "edition_revision": opts["publication_revision"],
                "evidence_digest": fingerprint,
                "result": decision["result"],
                "reason": decision["reason"],
                "answer": answer["answer"],
                "status": answer["status"],
                "complete": set(case.get("required_chunks", [])) <= chunk_ids
                and required_pages <= received_pages,
                "issues": sorted(set(issues)),
                "missing": missing,
                "citations": refs,
            }
        )
    return report
