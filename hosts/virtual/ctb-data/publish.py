"""Promote verified, immutable public candle pairs on a stable NFS mount."""

import argparse
import contextlib
import datetime as dt
import fcntl
import hashlib
import json
import os
import re
import shutil
import stat
import tempfile
from collections.abc import Iterable
from pathlib import Path

from ctb_bitvavo.curated import CuratedArtifact
from ctb_bitvavo.minute_candles import (
    MinuteArtifact,
    MinuteCandleQuery,
    MinuteOutcome,
    read_minute_candles,
)
from ctb_bitvavo.query import (
    DailyCandleQuery,
    SelectedDay,
    UnavailableDay,
    read_daily_candles,
)

DATA = Path("/srv/ctb-data")
MARKETS = ["BTC-EUR", "ADA-EUR"]
MINUTE = dt.timedelta(minutes=1)
SEED_END = dt.datetime(2026, 12, 6, 22, 53, tzinfo=dt.UTC)
SEED_DAILY = dt.date(2026, 12, 6)
DAILY, INTRADAY = "daily-candles", "minute-candles"
CONTRACTS = {
    DAILY: (CuratedArtifact, "01a1178c-a040-77a4-a5cb-17963d521711"),
    INTRADAY: (MinuteArtifact, "01a11cf2-d724-7796-ac84-a69c0cc34602"),
}
CURATED = Path("var/data/curated")
ODCS = Path("var/contracts/odcs")


def require(ok: object, message: str) -> None:
    if not ok:
        raise ValueError(message)


def read_safe(root: Path, path: str | Path, limit: int) -> bytes:
    """Open components without following links; the producer cannot redirect a read."""
    relative = Path(path)
    require(not relative.is_absolute() and ".." not in relative.parts, "Unsafe source")
    device = root.stat().st_dev
    with contextlib.ExitStack() as stack:
        fd = os.open(root, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
        stack.callback(os.close, fd)
        for index, part in enumerate(relative.parts):
            flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK
            if index < len(relative.parts) - 1:
                flags |= os.O_DIRECTORY
            fd = os.open(part, flags, dir_fd=fd)
            stack.callback(os.close, fd)
            require(os.fstat(fd).st_dev == device, "Unexpected source mount")
        info = os.fstat(fd)
        require(
            stat.S_ISREG(info.st_mode)
            and info.st_nlink == 1
            and 0 < info.st_size <= limit,
            f"Unsafe file: {relative}",
        )
        with os.fdopen(fd, "rb", closefd=False) as stream:
            content = stream.read(info.st_size + 1)
        end = os.fstat(fd)
        require(
            len(content) == info.st_size
            and end.st_mtime_ns == info.st_mtime_ns
            and end.st_ctime_ns == info.st_ctime_ns,
            f"Changed file: {relative}",
        )
        return content


def target_path(path: Path) -> Path:
    path = Path(path)
    for base in (CURATED, ODCS):
        if path.is_relative_to(base):
            return Path(base.name) / path.relative_to(base)
    raise ValueError("Artifact is outside the publication roots")


def valid(statuses: Iterable[MinuteOutcome | SelectedDay | UnavailableDay]) -> bool:
    return all(
        x.availability == "available" and x.freshness == "current" for x in statuses
    )


def select(
    root: Path, previous: dt.datetime, daily_from: dt.date, now: dt.datetime
) -> tuple[dict[str, str], dt.datetime, dt.date] | None:
    head = now.replace(second=0, microsecond=0) - 2 * MINUTE
    end = min(head, previous + 120 * MINUTE)
    if end <= previous:
        return None
    paths = {}
    start = max(SEED_END - 5 * MINUTE, previous - 5 * MINUTE)
    for market in MARKETS:
        result = read_minute_candles(
            root, MinuteCandleQuery(market=market, start=start, end=end)
        )
        tail = [row for row in result.minutes if row.candle_start >= end - 5 * MINUTE]
        if not result.lookup_complete or len(tail) != 5 or not valid(tail):
            return None
        # A hole inside the newly admitted interval must not be silently skipped.
        following = [row for row in result.minutes if row.candle_start >= previous]
        if len(following) != (end - previous) // MINUTE or not valid(following):
            return None
        for row in result.minutes:
            if valid([row]) and row.manifest_path is not None:
                paths[row.manifest_path] = INTRADAY

    daily_to = (now - 5 * MINUTE).date()
    if daily_to > daily_from:
        upcoming = read_daily_candles(
            root, DailyCandleQuery(markets=MARKETS, start=daily_from, end=daily_to)
        )
        if upcoming.complete and valid(upcoming.days):
            paths.update(
                {
                    row.manifest_path: DAILY
                    for row in upcoming.days
                    if isinstance(row, SelectedDay)
                }
            )
        else:
            daily_to = daily_from
    return paths, end, daily_to


def artifacts(
    root: Path, selected: dict[str, str]
) -> tuple[dict[Path, tuple[bytes, bytes]], dict[Path, bytes]]:
    batches = {}
    contracts = {}
    for ref, dataset in selected.items():
        path = Path(ref)
        parts = path.parts
        require(
            len(parts) == (11 if dataset == INTRADAY else 10)
            and parts[:6] == (*CURATED.parts, "bitvavo", "public", dataset)
            and parts[6] in MARKETS
            and re.fullmatch(r"[a-f0-9]{64}", parts[-2])
            and path.name == "manifest.json",
            "Unexpected public receipt location",
        )
        kind, contract_id = CONTRACTS[dataset]
        raw = read_safe(root, path, 1024 * 1024)
        manifest = kind.model_validate_json(raw)
        parquet = path.with_name("data.parquet")
        require(manifest.parquet_path == parquet.as_posix(), "Unexpected Parquet path")
        body = read_safe(root, parquet, min(32 * 1024 * 1024, manifest.parquet_bytes))
        require(
            len(body) == manifest.parquet_bytes
            and hashlib.sha256(body).hexdigest() == manifest.parquet_sha256,
            "Parquet bytes do not match the receipt",
        )
        contract = manifest.data_contract
        require(
            contract is not None and str(contract.id) == contract_id,
            "Unexpected contract",
        )
        contract_path = contract.definition_path(root).relative_to(root)
        if contract_path not in contracts:
            content = read_safe(root, contract_path, 1024 * 1024)
            require(
                hashlib.sha256(content).hexdigest() == contract.sha256,
                "ODCS hash mismatch",
            )
            contracts[contract_path] = content
        batches[path.parent] = (raw, body)
    return batches, contracts


def fixed_dir(root: Path, relative: Path) -> Path:
    entered = root
    for step in relative.parts:
        entered /= step
        try:
            entered.mkdir(mode=0o755)
        except FileExistsError:
            pass
        else:
            entered.chmod(0o755)
        require(
            entered.is_dir()
            and not entered.is_symlink()
            and entered.stat().st_uid == 0,
            f"Unsafe destination directory: {relative}",
        )
    return entered


def sync_dir(path: Path) -> None:
    fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def write(path: Path, content: bytes) -> None:
    with path.open("xb") as stream:
        stream.write(content)
        stream.flush()
        os.fchmod(stream.fileno(), 0o444)
        os.fsync(stream.fileno())


def promote(
    live: Path,
    stage: Path,
    batches: dict[Path, tuple[bytes, bytes]],
    contracts: dict[Path, bytes],
) -> int:
    # Validate the whole batch before the first move. Replays never overwrite content.
    for path, content in contracts.items():
        dest = live / target_path(path)
        if os.path.lexists(dest):
            require(
                read_safe(live, target_path(path), len(content)) == content,
                "ODCS collision",
            )
    for path, (raw, data) in batches.items():
        target = target_path(path)
        if os.path.lexists(live / target):
            for name, content in (("manifest.json", raw), ("data.parquet", data)):
                require(
                    read_safe(live, target / name, len(content)) == content,
                    "Artifact collision",
                )

    added = 0
    for index, (path, content) in enumerate(contracts.items()):
        rel = target_path(path)
        parent = fixed_dir(live, rel.parent)
        dest = parent / rel.name
        if not os.path.lexists(dest):
            staged = stage / f"contract-{index}"
            write(staged, content)
            staged.rename(dest)
            sync_dir(parent)
    for index, (path, (raw, data)) in enumerate(batches.items()):
        rel = target_path(path)
        parent = fixed_dir(live, rel.parent)
        dest = parent / rel.name
        if not os.path.lexists(dest):
            staged = stage / f"artifact-{index}"
            staged.mkdir(mode=0o755)
            write(staged / "manifest.json", raw)
            write(staged / "data.parquet", data)
            staged.chmod(0o755)
            sync_dir(staged)
            staged.rename(dest)
            sync_dir(parent)
            added += 1
    return added


def verify_mount(uuid: str) -> None:
    device = (Path("/dev/disk/by-uuid") / uuid).stat()
    mounted = DATA.stat().st_dev
    require(
        stat.S_ISBLK(device.st_mode)
        and device.st_rdev == mounted
        and mounted != Path("/").stat().st_dev,
        "Invalid data device",
    )
    for line in Path("/proc/self/mountinfo").read_text().splitlines():
        mount, _, backing = line.partition(" - ")
        fields = mount.split()
        if fields[4] == str(DATA) and backing.split()[0] == "ext4":
            require(
                {"nodev", "nosuid", "noexec"} <= set(fields[5].split(",")),
                "Missing required mount flags",
            )
            return
    raise ValueError("Approved ext4 disk is not mounted")


def publish(uuid: str, seed: str) -> None:
    require(os.geteuid() == 0, "The publication service must run as root")
    require(DATA.resolve(strict=True) == DATA, "Invalid data mount path")
    verify_mount(uuid)
    incoming, snapshots, root = (
        DATA / name for name in ("incoming", "snapshots", "producer")
    )
    require(
        not any(p.is_symlink() for p in (incoming, snapshots, root)), "Unsafe directory"
    )
    live = snapshots / "ctb-dashboard-live"
    with (incoming / ".ctb-live.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        with tempfile.TemporaryDirectory(prefix=".ctb-live-", dir=incoming) as temp:
            stage = Path(temp)
            if not os.path.lexists(live):
                initial = snapshots / seed
                require(
                    initial.is_dir() and not initial.is_symlink(),
                    "Missing validated seed",
                )
                for path in initial.rglob("*"):
                    info = path.lstat()
                    require(
                        stat.S_ISDIR(info.st_mode)
                        or (stat.S_ISREG(info.st_mode) and info.st_nlink == 1),
                        "Unsafe seed",
                    )
                seeded = stage / "seed"
                shutil.copytree(initial, seeded)
                for directory, _, filenames in os.walk(seeded, topdown=False):
                    folder = Path(directory)
                    for name in filenames:
                        with (folder / name).open("rb") as file:
                            os.fsync(file.fileno())
                    folder.chmod(0o755)
                    sync_dir(folder)
                seeded.rename(live)
                sync_dir(snapshots)
            require(
                live.is_dir() and not live.is_symlink() and live.stat().st_uid == 0,
                "Unsafe live publication directory",
            )
            for name in ("curated", "odcs"):
                base = live / name
                require(
                    base.is_dir() and not base.is_symlink() and base.stat().st_uid == 0,
                    "Unsafe or missing stable mount directory",
                )
            receipt = live / "publication.json"
            previous, daily_from = SEED_END, SEED_DAILY
            if os.path.lexists(receipt):
                state = json.loads(read_safe(live, receipt.name, 16384))
                previous = dt.datetime.fromisoformat(state["minute_through"])
                daily_from = dt.date.fromisoformat(state["daily_through"])
            now = dt.datetime.now(dt.UTC)
            require(
                SEED_END <= previous <= now and SEED_DAILY <= daily_from <= now.date(),
                "Invalid publication watermark",
            )
            selected = select(root, previous, daily_from, now)
            if selected is None:
                print(
                    "Deferred: neither existing published artifact nor watermark changed."
                )
                return
            paths, end, daily_to = selected
            batches, contracts = artifacts(root, paths)
            added = promote(live, stage, batches, contracts)
            report = {
                "minute_through": end.isoformat(),
                "daily_through": daily_to.isoformat(),
                "new_artifacts": added,
                "markets": MARKETS,
            }
            sealed = stage / receipt.name
            write(sealed, (json.dumps(report, sort_keys=True) + "\n").encode())
            sealed.replace(receipt)
            sync_dir(live)
            print(json.dumps(report, sort_keys=True))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--uuid", required=True)
    parser.add_argument("--seed", required=True)
    args = parser.parse_args()
    require(
        re.fullmatch(r"[a-f0-9-]{36}", args.uuid)
        and re.fullmatch(r"ctb-candles-[0-9]{8}T[0-9]{6}Z", args.seed),
        "Invalid site settings",
    )
    publish(args.uuid, args.seed)
