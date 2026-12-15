#!/usr/bin/env python3
"""
Pure stdlib Python 3 curator for Refine's remote model & pricing catalogs.
Preserves last-known-good provider entries if any upstream source fails or returns empty.
"""

from __future__ import annotations

import argparse
import datetime as dt
import hashlib
import json
import math
import pathlib
import sys
from typing import Any, Callable, Dict, List, Optional, Tuple


DEFAULT_BASELINE_PATH = pathlib.Path(__file__).resolve().parent / "baseline-catalog.json"


def sha256_hex(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def validate_model_catalog(catalog: Dict[str, Any]) -> None:
    if catalog.get("schemaVersion") != 1:
        raise ValueError("models-catalog schemaVersion must be 1")
    providers = catalog.get("providers")
    if not isinstance(providers, list) or not providers:
        raise ValueError("models-catalog providers must be a non-empty list")

    seen_providers = set()
    for provider in providers:
        pid = provider.get("providerID")
        if not isinstance(pid, str) or not pid.strip():
            raise ValueError("providerID must be a non-empty string")
        if pid in seen_providers:
            raise ValueError(f"duplicate providerID: {pid}")
        seen_providers.add(pid)

        models = provider.get("models")
        if not isinstance(models, list) or not models:
            raise ValueError(f"provider {pid} must contain at least 1 model")

        seen_models = set()
        for model in models:
            mid = model.get("id")
            if not isinstance(mid, str) or not mid.strip():
                raise ValueError(f"provider {pid} contains empty model id")
            if mid in seen_models:
                raise ValueError(f"provider {pid} contains duplicate model id: {mid}")
            seen_models.add(mid)


def validate_pricing_catalog(catalog: Dict[str, Any]) -> None:
    if catalog.get("schemaVersion") != 1:
        raise ValueError("pricing-catalog schemaVersion must be 1")
    entries = catalog.get("entries")
    if not isinstance(entries, list) or not entries:
        raise ValueError("pricing-catalog entries must be a non-empty list")

    for entry in entries:
        pattern = entry.get("modelPattern")
        if not isinstance(pattern, str) or not pattern.strip():
            raise ValueError("pricing entry modelPattern must be non-empty")
        currency = entry.get("currency")
        if currency not in ("USD", "CNY"):
            raise ValueError(f"invalid currency {currency} for {pattern}")
        for field in ("inputPer1M", "outputPer1M"):
            val = entry.get(field)
            if not isinstance(val, (int, float)) or math.isnan(val) or math.isinf(val) or val < 0:
                raise ValueError(f"invalid {field} for {pattern}")
        for optional_field in ("cachedInputPer1M", "reasoningPer1M"):
            val = entry.get(optional_field)
            if val is not None and (not isinstance(val, (int, float)) or math.isnan(val) or math.isinf(val) or val < 0):
                raise ValueError(f"invalid {optional_field} for {pattern}")


def canonical_without_timestamp(payload: Dict[str, Any]) -> str:
    clone = dict(payload)
    clone.pop("generatedAt", None)
    return json.dumps(clone, sort_keys=True, ensure_ascii=False)


def build_catalogs(
    baseline: Dict[str, Any],
    fetchers: Optional[Dict[str, Callable[[], Optional[Dict[str, Any]]]]] = None,
    now_utc: Optional[str] = None,
) -> Tuple[Dict[str, Any], Dict[str, Any], List[str]]:
    timestamp = now_utc or dt.datetime.now(dt.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    warnings: List[str] = []
    merged_providers: List[Dict[str, Any]] = []

    for base_provider in baseline.get("providers", []):
        pid = base_provider["providerID"]
        if fetchers and pid in fetchers:
            try:
                fetched = fetchers[pid]()
                if fetched and isinstance(fetched.get("models"), list) and len(fetched["models"]) > 0:
                    merged_providers.append(fetched)
                    continue
                warnings.append(f"⚠️ Provider '{pid}' returned empty models; preserved baseline entries.")
            except Exception as exc:  # noqa: BLE001
                warnings.append(f"⚠️ Provider '{pid}' fetch failed ({exc}); preserved baseline entries.")
        merged_providers.append(base_provider)

    models_catalog = {
        "schemaVersion": baseline.get("schemaVersion", 1),
        "catalogVersion": baseline.get("catalogVersion", "2026.12.15.1"),
        "generatedAt": timestamp,
        "providers": merged_providers,
    }
    pricing_catalog = {
        "schemaVersion": baseline.get("schemaVersion", 1),
        "catalogVersion": baseline.get("catalogVersion", "2026.12.15.1"),
        "generatedAt": timestamp,
        "entries": baseline.get("pricingEntries", []),
    }

    validate_model_catalog(models_catalog)
    validate_pricing_catalog(pricing_catalog)
    return models_catalog, pricing_catalog, warnings


def write_with_checksum(output_dir: pathlib.Path, filename: str, payload: Dict[str, Any]) -> pathlib.Path:
    output_dir.mkdir(parents=True, exist_ok=True)
    target = output_dir / filename
    raw = (json.dumps(payload, indent=2, ensure_ascii=False) + "\n").encode("utf-8")
    target.write_bytes(raw)
    checksum_path = output_dir / f"{filename}.sha256"
    checksum_path.write_text(f"{sha256_hex(raw)}  {filename}\n", encoding="utf-8")
    return target


def has_substantive_changes(existing_path: pathlib.Path, new_payload: Dict[str, Any]) -> bool:
    if not existing_path.exists():
        return True
    try:
        existing = json.loads(existing_path.read_text(encoding="utf-8"))
        return canonical_without_timestamp(existing) != canonical_without_timestamp(new_payload)
    except Exception:  # noqa: BLE001
        return True


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Curate and validate Refine remote catalogs.")
    parser.add_argument("--mode", choices=("validate-only", "fetch"), default="validate-only")
    parser.add_argument("--baseline", type=pathlib.Path, default=DEFAULT_BASELINE_PATH)
    parser.add_argument("--output-dir", type=pathlib.Path, default=None)
    parser.add_argument("--existing-dir", type=pathlib.Path, default=None)
    args = parser.parse_args(argv)

    baseline = json.loads(args.baseline.read_text(encoding="utf-8"))
    models_catalog, pricing_catalog, warnings = build_catalogs(baseline)

    for warning in warnings:
        print(warning, file=sys.stderr)

    models_changed = True
    pricing_changed = True
    if args.existing_dir:
        models_changed = has_substantive_changes(args.existing_dir / "models-catalog.json", models_catalog)
        pricing_changed = has_substantive_changes(args.existing_dir / "pricing-catalog.json", pricing_catalog)

    if args.output_dir:
        write_with_checksum(args.output_dir, "models-catalog.json", models_catalog)
        write_with_checksum(args.output_dir, "pricing-catalog.json", pricing_catalog)

    print(
        json.dumps(
            {
                "status": "ok",
                "mode": args.mode,
                "providers": len(models_catalog["providers"]),
                "pricingEntries": len(pricing_catalog["entries"]),
                "changed": models_changed or pricing_changed,
                "warnings": len(warnings),
            }
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
