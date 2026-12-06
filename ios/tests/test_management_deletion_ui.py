"""Manager UI wiring checks and the portable trash batch regression."""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import unittest


SOURCES = Path(__file__).resolve().parents[1] / "PhiMod" / "Sources"
MANAGER = (SOURCES / "PMContentUI.mm").read_text(encoding="utf-8")
TRASH = (SOURCES / "PMTrashUI.mm").read_text(encoding="utf-8")


def method(source, signature):
    return source.split(signature, 1)[1].split("\n- (", 1)[0]


class ChapterDeletionUI(unittest.TestCase):
    def test_both_confirmed_choices_use_store_contract(self):
        actions = method(MANAGER, "didSelectRowAtIndexPath:")
        local = actions.split('![id isEqualToString:@"pm_local"]', 1)[1]
        for choice in ("YES", "NO"):
            self.assertIn(f"confirmRemovalOfChapter:id title:title trashOwnedSongs:{choice}", local)
        confirm = method(MANAGER, "- (void)confirmRemovalOfChapter:")
        self.assertIn("UIAlertActionStyleCancel handler:nil", confirm)
        destructive = confirm.split("UIAlertActionStyleDestructive handler:", 1)[1]
        self.assertIn("removeChapter:identifier trashOwnedSongs:trashOwnedSongs error:&error", destructive)
        self.assertIn("if (!ok) [self message:", destructive)
        self.assertNotIn('removeObjectAtIndex:', local)


class TrashSelectionUI(unittest.TestCase):
    def test_row_selection_preserves_single_item_actions(self):
        tap = method(TRASH, "didSelectRowAtIndexPath:")
        selecting, single = tap.split("UIAlertController *sheet", 1)
        self.assertIn("_selected.erase(entry.token)", selecting)
        self.assertIn("_selected.insert(entry.token)", selecting)
        self.assertIn("if (entry.restorable)", single)
        self.assertIn("processEntries:TrashRows{entry} restore:YES", single)
        self.assertIn("confirmEntries:TrashRows{entry} restore:NO", single)
        self.assertIn("popoverPresentationController.sourceRect", single)

    def test_confirm_uses_original_batch_and_not_live_rows(self):
        for action, flag in (("restoreSelected", "YES"), ("deleteSelected", "NO")):
            self.assertIn(f"confirmEntries:[self selectedEntriesForRestore:{flag}] restore:{flag}",
                          method(TRASH, f"- (void){action}"))
        confirm = method(TRASH, "- (void)confirmEntries:")
        self.assertIn("UIAlertActionStyleCancel handler:nil", confirm)
        self.assertIn("_selected.size() - entries.size()", confirm)
        self.assertIn("[self processEntries:entries restore:restore]", confirm)
        self.assertNotIn("self.entries[", confirm)

    def test_controller_uses_verified_batch_path(self):
        self.assertIn("pmtrash::toggleAll(_rows, _selected)", method(TRASH, "- (void)toggleAll"))
        self.assertIn("pmtrash::selectedEntries(_rows, _selected, restore)", TRASH)
        run = method(TRASH, "- (void)processEntries:")
        self.assertIn("pmtrash::apply<TrashTokens>(entries, restore", run)
        self.assertLess(run.index("restoreTrash:row.token"), run.index("deleteTrash:row.token"))
        self.assertIn("showEntries:remaining completed:completed", run)
        self.assertIn("pmtrash::refreshSelection(_rows, _selected, completed)", TRASH)

    def test_bulk_decisions_on_host(self):
        compiler = os.environ.get("CXX") or shutil.which("c++") or shutil.which("cl")
        if not compiler:
            self.skipTest("Set CXX to a C++17 compiler to run the trash batch test")
        source = Path(__file__).with_name("PMTrashUIBulkTest.cpp").resolve()
        with tempfile.TemporaryDirectory() as tmp:
            exe = Path(tmp) / ("trash-test.exe" if os.name == "nt" else "trash-test")
            if Path(compiler).stem.lower() == "cl":
                args = [compiler, "/nologo", "/EHsc", "/std:c++17", str(source), "/Fe:" + str(exe)]
            else:
                args = [compiler, "-std=c++17", str(source), "-o", str(exe)]
            subprocess.run(args, cwd=tmp, check=True)
            subprocess.run([str(exe)], cwd=tmp, check=True)


if __name__ == "__main__":
    unittest.main()
