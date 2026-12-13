"""The coverage gate fails a pull request when a contract under src/ loses coverage."""
import importlib.util
import pathlib

ROOT = pathlib.Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("coverage_gate", ROOT / ".github/scripts/coverage_gate.py")
gate = importlib.util.module_from_spec(spec)
spec.loader.exec_module(gate)


def lcov(path, lf, lh, brf, brh, fnf, fnh):
    return (f"TN:\nSF:{path}\nFNF:{fnf}\nFNH:{fnh}\nLF:{lf}\nLH:{lh}\n"
            f"BRF:{brf}\nBRH:{brh}\nend_of_record\n")


def run(tmp_path, text, minimum="100"):
    report = tmp_path / "lcov.info"
    report.write_text(text, encoding="utf-8")
    return gate.main([str(report), "--min", minimum])


def test_full_coverage_passes(tmp_path):
    assert run(tmp_path, lcov("src/MilestoneEscrow.sol", 148, 148, 32, 32, 21, 21)) == 0


def test_one_missed_branch_fails(tmp_path):
    assert run(tmp_path, lcov("src/MilestoneEscrow.sol", 148, 148, 32, 31, 21, 21)) == 1


def test_one_missed_line_fails(tmp_path):
    assert run(tmp_path, lcov("src/MilestoneEscrow.sol", 148, 147, 32, 32, 21, 21)) == 1


def test_one_missed_function_fails(tmp_path):
    assert run(tmp_path, lcov("src/MilestoneEscrow.sol", 148, 148, 32, 32, 21, 20)) == 1


def test_test_helpers_in_src_test_do_not_count(tmp_path):
    text = (lcov("src/MilestoneEscrow.sol", 10, 10, 2, 2, 3, 3)
            + lcov("src/test/MockUSDC.sol", 4, 2, 0, 0, 2, 1))
    assert run(tmp_path, text) == 0


def test_tests_and_libraries_do_not_count(tmp_path):
    text = (lcov("src/MilestoneEscrow.sol", 10, 10, 2, 2, 3, 3)
            + lcov("test/invariant/EscrowHandler.sol", 50, 10, 8, 1, 9, 2)
            + lcov("lib/openzeppelin-contracts/contracts/x.sol", 9, 0, 0, 0, 1, 0))
    assert run(tmp_path, text) == 0


def test_a_report_without_contracts_fails(tmp_path):
    assert run(tmp_path, lcov("test/A.t.sol", 1, 1, 0, 0, 1, 1)) == 1


def test_windows_paths_are_understood(tmp_path):
    assert run(tmp_path, lcov("src\\MilestoneEscrow.sol", 10, 9, 0, 0, 1, 1)) == 1
