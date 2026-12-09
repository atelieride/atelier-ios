"""Tests for scripts/ui_tests.py: python3 -I -m unittest discover -s scripts/tests"""
import json
import os
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import ui_tests  # noqa: E402


def write(folder, name, text):
    path = Path(folder) / name
    path.write_text(text)
    return path


class ReadTests(unittest.TestCase):
    def test_reads_each_class_and_its_tests_and_leaves_the_separate_ones_out(self):
        with tempfile.TemporaryDirectory() as folder:
            write(folder, "Main.swift", "import XCTest\n\nfinal class MainTests: AtelierUITestCase {\n"
                  "    func testOne() {}\n    func testTwo() throws {}\n    private func helper() {}\n}\n\n"
                  "extension XCUIElement {\n    func tapSoon() {}\n}\n")
            write(folder, "More.swift", "extension MainTests {\n    func testThree() {}\n}\n")
            write(folder, "Live.swift", "final class AtelierLiveTests: XCTestCase {\n    func testLive() {}\n}\n")
            write(folder, "Support.swift", "class AtelierUITestCase: XCTestCase {\n    func launch() {}\n}\n")
            self.assertEqual(sorted(ui_tests.read_tests(folder)),
                             ["MainTests/testOne", "MainTests/testThree", "MainTests/testTwo"])

    def test_the_class_of_a_test_file(self):
        with tempfile.TemporaryDirectory() as folder:
            path = write(folder, "Motion.swift", "final class MotionUITests: AtelierUITestCase {\n"
                         "    func testA() {}\n}\n")
            self.assertEqual(ui_tests.classes_in(path), {"MotionUITests"})


class Plan(unittest.TestCase):
    def test_every_test_runs_once_and_the_simulators_finish_close_together(self):
        durations = {"C/t1": 100, "C/t2": 90, "C/t3": 80, "C/t4": 20, "C/t5": 10, "C/t6": 10}
        shards = ui_tests.plan(list(durations), 3, durations, unit=True)
        items = [item for shard in shards for item in shard]
        self.assertEqual(sorted(items), sorted(["AtelierCoreTests"] + [f"AtelierUITests/{t}" for t in durations]))
        loads = [sum(durations.get(i.removeprefix("AtelierUITests/"), ui_tests.UNIT_SECONDS) for i in s)
                 for s in shards]
        # The unit tests (45 s) must share a simulator with one of the three long tests: 80 + 45 is the best there is.
        self.assertLessEqual(max(loads), 125)

    def test_no_empty_shard_when_there_are_more_simulators_than_tests(self):
        shards = ui_tests.plan(["C/t1"], 3, {"C/t1": 10}, unit=False)
        self.assertEqual(shards, [["AtelierUITests/C/t1"]])

    def test_an_unknown_test_counts_as_the_median(self):
        durations = {"C/a": 10, "C/b": 20, "C/c": 30}
        self.assertEqual(ui_tests.duration_of("C/new", durations), 20)


class Affected(unittest.TestCase):
    TESTS = ["AtelierUITests/testOpenTerminalAndType", "AtelierUITests/testPairingByCode",
             "MotionUITests/testTheTerminalShowsItsTitleOnce", "MotionUITests/testLaunchCoversThenLeavesByItself",
             "LookUITests/testAlwaysDarkTerminals", "WidgetGalleryUITests/testNeedsYouAndOverview"]

    def select(self, files, test_files=None):
        return ui_tests.affected(files, self.TESTS, test_files or {})

    def test_docs_and_scripts_select_no_ui_test(self):
        everything, selected, _ = self.select(["docs/x.md", "scripts/test.sh", "Tests/AtelierCoreTests/AT.swift"])
        self.assertFalse(everything)
        self.assertEqual(selected, set())

    def test_a_terminal_file_selects_the_terminal_tests_only(self):
        everything, selected, _ = self.select(["App/Sources/Terminal/TerminalScreen.swift"])
        self.assertFalse(everything)
        self.assertIn("AtelierUITests/testOpenTerminalAndType", selected)
        self.assertIn("MotionUITests/testTheTerminalShowsItsTitleOnce", selected)
        self.assertIn("LookUITests/testAlwaysDarkTerminals", selected)
        self.assertNotIn("AtelierUITests/testPairingByCode", selected)
        self.assertNotIn("MotionUITests/testLaunchCoversThenLeavesByItself", selected)

    CONVERSATION = ["AtelierUITests/testSendAPromptAndSeeItAnswered", "AtelierUITests/testPlanCard",
                    "AtelierUITests/testASlowNewSessionOpensWhenThePersonWaited",
                    "AtelierUITests/testSettingsChoosesTheTerminalStyle", "AtelierUITests/testTerminalStyleEscAndTab",
                    "AtelierUITests/testSwitchingToTheTerminalStyleKeepsTheReadersPlace",
                    "WidgetLinkUITests/testOpenLinkOpensTheConversation"]

    def test_a_conversation_file_selects_the_conversation_tests_only(self):
        for path in ["App/Sources/Conversation/DialogCard.swift", "Sources/AtelierCore/Conversation/Markdown.swift",
                     "App/Sources/Debug/FakeHostProbe.swift"]:
            everything, selected, _ = ui_tests.affected([path], self.TESTS + self.CONVERSATION, {})
            self.assertFalse(everything, path)
            self.assertEqual(selected, set(self.CONVERSATION), path)

    def test_the_style_picker_selects_the_test_that_chooses_a_style(self):
        everything, selected, _ = ui_tests.affected(["App/Sources/Settings/SessionStylePicker.swift"],
                                                    self.TESTS + self.CONVERSATION, {})
        self.assertFalse(everything)
        self.assertIn("AtelierUITests/testSettingsChoosesTheTerminalStyle", selected)
        self.assertNotIn("AtelierUITests/testPairingByCode", selected)

    def test_the_session_screen_selects_the_conversation_and_the_terminal_tests(self):
        everything, selected, _ = ui_tests.affected(["App/Sources/Conversation/SessionScreen.swift"],
                                                    self.TESTS + self.CONVERSATION, {})
        self.assertFalse(everything)
        self.assertLessEqual(set(self.CONVERSATION), selected)
        self.assertIn("AtelierUITests/testOpenTerminalAndType", selected)
        self.assertIn("MotionUITests/testTheTerminalShowsItsTitleOnce", selected)
        self.assertNotIn("AtelierUITests/testPairingByCode", selected)

    CHANGES = ["ChangesUITests/testChangesOpenOnThisSession", "ChangesUITests/testThePillOpensChanges",
               "ChangesUITests/testTheMenuOpensChanges", "ChangesUITests/testToReviewOffersEachSessionsFiles",
               "ChangesUITests/testNoPillWithAnOlderAtelier", "ChangesUITests/testTheCountsChangeInPlace"]

    def test_the_ways_into_changes_select_their_tests(self):
        tests = self.TESTS + self.CONVERSATION + self.CHANGES
        # The pill and the popup's button are Changes' own: every Changes test.
        _, pill, _ = ui_tests.affected(["App/Sources/Changes/ChangesPill.swift"], tests, {})
        self.assertEqual(pill, set(self.CHANGES))
        # The conversation's bottom row and its ··· menu: the pill's and the menu's tests, beside the conversation's.
        for path in ["App/Sources/Conversation/ConversationScreen.swift", "App/Sources/Conversation/BottomChips.swift"]:
            _, conversation, _ = ui_tests.affected([path], tests, {})
            self.assertLessEqual({"ChangesUITests/testThePillOpensChanges", "ChangesUITests/testTheMenuOpensChanges",
                                  "ChangesUITests/testNoPillWithAnOlderAtelier",
                                  "ChangesUITests/testTheCountsChangeInPlace"}, conversation, path)
            self.assertNotIn("ChangesUITests/testChangesOpenOnThisSession", conversation, path)
        # The home's control center: To review's files button.
        _, home, _ = ui_tests.affected(["App/Sources/Sessions/ControlPanel.swift"], tests, {})
        self.assertLessEqual({"ChangesUITests/testToReviewOffersEachSessionsFiles",
                              "ChangesUITests/testNoPillWithAnOlderAtelier"}, home)
        self.assertNotIn("ChangesUITests/testThePillOpensChanges", home)

    def test_a_file_no_area_knows_selects_everything(self):
        everything, _, reasons = self.select(["App/Sources/Somewhere/New.swift"])
        self.assertTrue(everything)
        self.assertIn("App/Sources/Somewhere/New.swift", " ".join(reasons))

    def test_a_foundation_selects_everything(self):
        self.assertTrue(self.select(["Sources/AtelierCore/Store/ComputerConnection.swift"])[0])
        self.assertTrue(self.select(["Atelier.xcodeproj/project.pbxproj"])[0])

    def test_a_changed_test_file_selects_its_class(self):
        everything, selected, _ = self.select(["Tests/AtelierUITests/MotionUITests.swift"],
                                              {"Tests/AtelierUITests/MotionUITests.swift": {"MotionUITests"}})
        self.assertFalse(everything)
        self.assertEqual(selected, {"MotionUITests/testTheTerminalShowsItsTitleOnce",
                                    "MotionUITests/testLaunchCoversThenLeavesByItself"})

    def test_a_removed_test_file_selects_nothing_of_its_own(self):
        everything, selected, _ = self.select(["Tests/AtelierUITests/Gone.swift"], {})
        self.assertFalse(everything)
        self.assertEqual(selected, set())


class Durations(unittest.TestCase):
    def test_reads_each_test_case_from_a_result_bundles_tests_json(self):
        tree = {"testNodes": [{"nodeType": "Test Plan", "children": [{"nodeType": "Unit test bundle", "children": [
            {"nodeType": "Test Suite", "name": "MotionUITests", "children": [
                {"nodeType": "Test Case", "name": "testA()", "durationInSeconds": 12.34, "result": "Passed"},
                {"nodeType": "Test Case", "name": "testB()", "durationInSeconds": 0.2, "result": "Skipped"}]}]}]}]}
        self.assertEqual(ui_tests.durations_from(tree), {"MotionUITests/testA": 12.3})

    def test_a_run_updates_what_it_measured_and_keeps_the_rest(self):
        tree = {"testNodes": [{"nodeType": "Test Suite", "name": "C", "children": [
            {"nodeType": "Test Case", "name": "testA()", "durationInSeconds": 30, "result": "Passed"}]}]}
        self.assertEqual(ui_tests.learned({"C/testA": 10, "C/testB": 20}, tree), {"C/testA": 30, "C/testB": 20})

    def test_round_trip_through_the_file(self):
        with tempfile.TemporaryDirectory() as folder:
            path = os.path.join(folder, "durations.tsv")
            ui_tests.save_durations(path, {"B/t": 2.0, "A/t": 1.5})
            self.assertEqual(ui_tests.load_durations(path), {"A/t": 1.5, "B/t": 2.0})
            self.assertTrue(Path(path).read_text().startswith("#"))


if __name__ == "__main__":
    unittest.main()
