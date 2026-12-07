"""Exercise producer admission against CTB's native local policy store."""

# ruff: noqa: S101
import shutil
from importlib import import_module
from pathlib import Path
from types import ModuleType
from unittest.mock import patch

import dagster as dg
import pytest
from ctb_bitvavo.candles import public_candle_ingestion
from ctb_dagster_runtime.admission import (
    PriorityPolicy,
    bootstrap_policy,
    configure_priority,
    current_revision,
    evaluate_admission,
)


@pytest.fixture
def producer(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> ModuleType:
    monkeypatch.setenv("CTB_PROJECT_ROOT", str(tmp_path))
    checks = import_module("checks")

    declared = tmp_path / "declared"
    declared.mkdir()
    runtime = tmp_path / "dagster-runtime"
    runtime.mkdir()
    shutil.copyfile(
        Path(__file__).parent / "config/priority.json", runtime / "priority.json"
    )
    monkeypatch.setattr(checks, "ROOT", tmp_path)
    monkeypatch.setattr(checks, "DECLARED_CONFIG", declared)
    return checks


@pytest.fixture
def operator_policy(producer: ModuleType) -> PriorityPolicy:
    policy = PriorityPolicy(
        research_markets=["BTC-EUR", "ADA-EUR", "ETH-EUR"],
        marketless_endpoints=["/ticker/price", "/ticker/book", "/ticker/24h"],
        reason="Test verified public markets capture",
    )
    (producer.DECLARED_CONFIG / "operator-priority.json").write_text(
        policy.model_dump_json()
    )
    declared = producer.load_operator_priority()
    assert declared == policy
    return policy


def test_apply_is_explicit_locked_and_idempotent(
    producer: ModuleType,
    operator_policy: PriorityPolicy,
    capsys: pytest.CaptureFixture[str],
) -> None:
    root = producer.ROOT
    with dg.DagsterInstance.ephemeral() as instance:
        assert producer.check_admission(instance, initialized=False) is None
        with pytest.raises(SystemExit, match="requires a declaration"):
            producer.apply_priority(None, operator_policy)
        assert current_revision(root) is None

        pinned = configure_priority(root, bootstrap_policy(root))
        assert (
            producer.check_admission(instance, operator_policy).revision_id
            == pinned.revision_id
        )
        with pytest.raises(SystemExit, match="requires a declaration"):
            producer.apply_priority(pinned, None)
        with (
            public_candle_ingestion(root),
            pytest.raises(SystemExit, match="retry after it finishes"),
        ):
            producer.apply_priority(pinned, operator_policy)
        assert current_revision(root).revision_id == pinned.revision_id

        producer.apply_priority(pinned, operator_policy)
        applied = producer.check_admission(instance, operator_policy)
        assert applied.policy == operator_policy
        assert applied.previous_revision == pinned.revision_id
        decision = evaluate_admission(root, instance)
        assert decision.reason == "research_and_marketless_endpoints"
        assert decision.allows(["ETH-EUR"])
        assert decision.allows(["*"], "/ticker/24h")
        assert not decision.allows(["DOGE-EUR"])
        assert not decision.allows(["*"], "/assets")

        with patch.object(producer, "configure_priority") as publish:
            producer.apply_priority(applied, operator_policy)
            publish.assert_not_called()
        assert capsys.readouterr().out.count(str(applied.revision_id)) == 2
        with pytest.raises(SystemExit, match="not declared"):
            producer.check_admission(instance)

        producer.apply_priority(applied, bootstrap_policy(root))
        rolled_back = current_revision(root)
        assert rolled_back.previous_revision == applied.revision_id
        assert (
            producer.check_admission(instance, operator_policy).revision_id
            == rolled_back.revision_id
        )


def test_reject_undeclared_revision_and_stale_apply(
    producer: ModuleType, operator_policy: PriorityPolicy
) -> None:
    root = producer.ROOT
    pinned = configure_priority(root, bootstrap_policy(root))
    other = configure_priority(
        root,
        operator_policy.model_copy(update={"reason": "Different capture"}),
        pinned.revision_id,
    )
    with (
        dg.DagsterInstance.ephemeral() as instance,
        pytest.raises(SystemExit, match="not declared"),
    ):
        producer.check_admission(instance, operator_policy)
    with pytest.raises(SystemExit, match="revision changed"):
        producer.apply_priority(pinned, operator_policy)
    assert current_revision(root).revision_id == other.revision_id


@pytest.mark.parametrize(
    "update",
    [
        {"research_markets": ["ADA-EUR", "ETH-EUR"]},
        {"marketless_endpoints": ["/ticker/price", "/ticker/book"]},
    ],
)
def test_declaration_must_preserve_fixed_scope(
    producer: ModuleType, operator_policy: PriorityPolicy, update: dict[str, list[str]]
) -> None:
    (producer.DECLARED_CONFIG / "operator-priority.json").write_text(
        operator_policy.model_copy(update=update).model_dump_json()
    )
    with pytest.raises(SystemExit, match="must retain BTC-EUR/ADA-EUR"):
        producer.load_operator_priority()
