import json
import pathlib
import tempfile
import unittest

import curate_catalogs


class CurateCatalogsTests(unittest.TestCase):
    def setUp(self) -> None:
        self.baseline = json.loads(curate_catalogs.DEFAULT_BASELINE_PATH.read_text(encoding="utf-8"))

    def test_baseline_validates_and_writes_sha256(self) -> None:
        models, pricing, warnings = curate_catalogs.build_catalogs(self.baseline)
        self.assertEqual(warnings, [])
        self.assertGreaterEqual(len(models["providers"]), 5)
        self.assertGreaterEqual(len(pricing["entries"]), 10)

        with tempfile.TemporaryDirectory() as tmp:
            out = pathlib.Path(tmp)
            curate_catalogs.write_with_checksum(out, "models-catalog.json", models)
            raw = (out / "models-catalog.json").read_bytes()
            checksum = (out / "models-catalog.json.sha256").read_text(encoding="utf-8").strip().split()[0]
            self.assertEqual(checksum, curate_catalogs.sha256_hex(raw))

    def test_single_provider_failure_preserves_baseline(self) -> None:
        def failing_fetcher():
            raise RuntimeError("upstream docs changed")

        def empty_fetcher():
            return {"providerID": "anthropic", "models": []}

        models, _, warnings = curate_catalogs.build_catalogs(
            self.baseline,
            fetchers={"openai": failing_fetcher, "anthropic": empty_fetcher},
        )
        self.assertEqual(len(warnings), 2)
        openai = next(p for p in models["providers"] if p["providerID"] == "openai")
        anthropic = next(p for p in models["providers"] if p["providerID"] == "anthropic")
        self.assertGreater(len(openai["models"]), 0)
        self.assertGreater(len(anthropic["models"]), 0)

    def test_duplicate_model_id_rejected(self) -> None:
        bad = {
            "schemaVersion": 1,
            "providers": [
                {
                    "providerID": "openai",
                    "models": [{"id": "gpt-4.1-mini"}, {"id": "gpt-4.1-mini"}],
                }
            ],
        }
        with self.assertRaises(ValueError):
            curate_catalogs.validate_model_catalog(bad)

    def test_idempotency_ignores_generated_at(self) -> None:
        models_a, _, _ = curate_catalogs.build_catalogs(self.baseline, now_utc="2026-12-15T01:00:00Z")
        models_b, _, _ = curate_catalogs.build_catalogs(self.baseline, now_utc="2026-12-16T01:00:00Z")
        with tempfile.TemporaryDirectory() as tmp:
            existing = pathlib.Path(tmp) / "models-catalog.json"
            existing.write_text(json.dumps(models_a), encoding="utf-8")
            self.assertFalse(curate_catalogs.has_substantive_changes(existing, models_b))


if __name__ == "__main__":
    unittest.main()
