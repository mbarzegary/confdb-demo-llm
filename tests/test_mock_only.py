import contextlib
import importlib.machinery
import importlib.util
import io
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch


ROOT = Path(__file__).resolve().parents[1]


def load_script(snap, script, common):
    source = ROOT / snap / "src"
    loader = importlib.machinery.SourceFileLoader(script.replace("-", "_"), str(source / "bin" / script))
    spec = importlib.util.spec_from_loader(loader.name, loader)
    module = importlib.util.module_from_spec(spec)
    with (
        patch.dict(os.environ, {"SNAP": str(source), "SNAP_COMMON": common}),
        patch.object(sys, "path", sys.path.copy()),
        patch.dict(sys.modules),
    ):
        loader.exec_module(module)
    return module


class MockOnlyTests(unittest.TestCase):
    def setUp(self):
        self.common = self.enterContext(tempfile.TemporaryDirectory())

    def test_catalog_add_defaults_to_mock_and_accepts_existing_option(self):
        cli = load_script("manager", "demo-llm-manager", self.common)
        for options in ([], ["--engine", "mock"]):
            with self.subTest(options=options):
                argv = ["demo-llm-manager", "catalog-add", "tiny-mock",
                        "--max-context", "4096", "--min-memory-mb", "64", *options]
                with (
                    patch.object(sys, "argv", argv),
                    patch.object(cli, "need_root"),
                    patch.object(cli, "view_set") as write,
                ):
                    cli.main()
                write.assert_called_once_with("llm-admin", {
                    "catalog.tiny-mock": {"engine": "mock", "max-context": 4096, "min-memory-mb": 64},
                })

    def test_catalog_add_rejects_unsupported_engine(self):
        cli = load_script("manager", "demo-llm-manager", self.common)
        argv = ["demo-llm-manager", "catalog-add", "tiny-mock",
                "--max-context", "4096", "--engine", "unsupported"]
        with patch.object(sys, "argv", argv), patch.object(cli, "view_set") as write:
            with contextlib.redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as error:
                cli.main()
        self.assertEqual(error.exception.code, 2)
        write.assert_not_called()

    def test_runner_applies_existing_mock_configuration(self):
        runner = load_script("runner", "run-server", self.common)
        desired = {
            "settings": {"model": "tiny-mock", "context-length": 2048, "temperature": 0.2,
                         "device": "auto", "threads": 4, "enabled": True},
            "catalog": {"tiny-mock": {"engine": "mock", "max-context": 4096, "min-memory-mb": 64}},
        }
        with patch.object(runner, "stop_engine"), patch.object(runner, "log"):
            with patch.object(runner.subprocess, "Popen") as start, patch.object(runner, "write_status") as status:
                runner.apply(desired)
        start.assert_called_once_with([
            sys.executable, str(ROOT / "runner" / "src" / "bin" / "mock-llm-server"),
            "--port", str(runner.PORT), "--model", "tiny-mock", "--temperature", "0.2",
            "--context-length", "2048", "--load-seconds", "3",
        ])
        status.assert_called_once_with(state="loading", model="tiny-mock", engine="mock", endpoint=runner.ENDPOINT)

    def test_runner_does_not_launch_unsupported_engine_from_stale_data(self):
        runner = load_script("runner", "run-server", self.common)
        desired = {
            "settings": {"model": "old-model", "enabled": True},
            "catalog": {"old-model": {"engine": "unsupported", "max-context": 4096}},
        }
        with patch.object(runner, "stop_engine"), patch.object(runner, "log"):
            with patch.object(runner.subprocess, "Popen") as start, patch.object(runner, "write_status") as status:
                runner.apply(desired)
        start.assert_not_called()
        status.assert_called_once_with(state="error", model="old-model", engine="unsupported",
                                       error="unsupported engine 'unsupported'; only mock is supported")


if __name__ == "__main__":
    unittest.main()
