"""Terminal completion, preview boundaries, and retail 4.0.4 save timing."""
from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import unittest

from test_song_interruption_gameplay import body

ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / 'PhiMod/Sources'


class DoorTerminalOutcome(unittest.TestCase):
    def test_production_door_controller(self):
        compiler = os.environ.get('CXX') or shutil.which('clang++') or shutil.which('g++') or shutil.which('cl')
        vcvars = Path('D:/Program Files (x86)/Microsoft Visual Studio/2019/Community/VC/Auxiliary/Build/vcvars64.bat')
        if not compiler and not (os.name == 'nt' and vcvars.is_file()):
            self.skipTest('C++17 compiler unavailable')
        base = os.environ.get('PM_INTERRUPTION_TEST_TMP')
        with tempfile.TemporaryDirectory(prefix='door-terminal-', dir=base) as folder:
            folder = Path(folder)
            source = ROOT / 'tests/PMDoorGameplayTest.cpp'
            output = folder / ('door.exe' if os.name == 'nt' else 'door')
            if not compiler or Path(compiler).name.lower() in ('cl', 'cl.exe'):
                command = [compiler or 'cl', '/nologo', '/std:c++17', '/EHsc', '/W4', '/WX', '/utf-8',
                           str(source), '/Fe:' + str(output), '/Fo:' + str(folder / 'door.obj')]
            else:
                command = [compiler, '-std=c++17', '-Wall', '-Wextra', '-Werror', str(source), '-o', str(output)]
            if not compiler:
                script = folder / 'build.cmd'
                script.write_text('@echo off\ncall "' + str(vcvars) + '" >nul\nif errorlevel 1 exit /b %errorlevel%\n' + subprocess.list2cmdline(command) + '\n', encoding='utf8')
                command = ['cmd.exe', '/d', '/c', str(script)]
            for cmd in (command, [str(output)]):
                result = subprocess.run(cmd, cwd=folder, capture_output=True, text=True, errors='replace', timeout=120)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_explicit_opt_in_and_exact_playing_owner(self):
        ui = (SOURCES / 'PMSongInterruption.mm').read_text('utf8')
        native = (SOURCES / 'PMSongInterruptionGameplay.inc').read_text('utf8')
        self.assertIn('_completeChallenge = [config[@"completeChallenge"] boolValue]', ui)
        self.assertIn('completeChallenge expects boolean', ui)
        self.assertIn('CFBooleanGetTypeID()', ui)
        query = body(ui, 'BOOL PMSongInterruptionCompletesChallenge(')
        self.assertIn('state.payload()', query)
        self.assertIn('payload->prepared.completeChallenge', query)
        acquire = body(native, 'void acquire(')
        self.assertIn('if(doorProgress==pc && PMSongInterruptionCompletesChallenge())terminalDoorProgress=pc;', acquire)
        begin = body(native, 'bool begin(NSString*identifier,int slot)')
        self.assertLess(begin.index('PMSongInterruptionLaunchCompletesChallenge'), begin.index('PMBeginSongInterruption('))
        complete = body(native, 'void complete(const Owner&o)')
        self.assertIn('gchandle_get_target(progressRoot)==pc', complete)
        self.assertIn('settleDoorTerminal(pc,ownAttempt?attempt.get():nullptr', complete)

    def test_full_presentation_before_outcome_before_user_exit(self):
        ui = (SOURCES / 'PMSongInterruption.mm').read_text('utf8')
        step = body(ui, '- (void)step:(CADisplayLink *)clock {')
        self.assertLess(step.index('state.claimAlert('), step.index('presentViewController:alert'))
        self.assertLess(step.index('alert.presentingViewController != owner.imageController'), step.index('if (completed) completed();'))
        self.assertLess(step.index('owner.completed = nil;'), step.index('if (completed) completed();'))
        self.assertLess(step.index('if (completed) completed();'), step.index('closeAction.enabled = YES'))
        self.assertIn('closeAction.enabled = NO', step)
        self.assertIn('self.completed = nil', body(ui, '- (void)clearUI {'))
        self.assertNotIn('completed()', body(ui, '- (void)close:(PMInterruptionTicket)ticket {'))
        door = (SOURCES / 'PMDoorRun.mm').read_text('utf8')
        terminal = body(door, 'BOOL PMDoorFinishTerminal(')
        self.assertLess(terminal.index('finishRun(YES,YES)'), terminal.index('PMDoorProgressBarrier()'))
        self.assertIn('[playing[@"nextSongs"] count]', terminal)
        self.assertIn('![playing[@"terminal"] boolValue]', terminal)
        self.assertIn('if(clear && [run[@"terminal"] boolValue] && !terminal)', body(door, 'static void finishRun('))
        self.assertIn('if (armed && prepared.completeChallenge) (void)PMDoorSetPendingTerminal(chartID, slot);', ui)

    def test_preview_never_uses_writer_or_first_clear_handoff(self):
        source = (SOURCES / 'PMDoorRun.mm').read_text('utf8')
        finish = body(source, 'static void finishRun(')
        preview = body(finish, 'if([run[@"preview"] boolValue])')
        self.assertIn('publishPreviewOutcome(run,clear)', preview)
        self.assertIn('return;', preview)
        self.assertNotIn('enqueueOutcome', preview)
        self.assertNotIn('handoff.issue', preview)
        for name in ('void publishPreviewOutcome(', 'NSDictionary *PMDoorPreviewOutcomeSnapshot(',
                     'BOOL PMDoorAckPreviewOutcome(', 'void PMDoorDiscardPreviewOutcome('):
            method = body(source, name)
            self.assertIn('std::lock_guard<std::mutex> lock(previewMutex)', method)
            self.assertNotIn('enqueueOutcome', method)
        self.assertNotIn('previewOutcome=nil', body(source, 'NSDictionary *PMDoorPreviewOutcomeSnapshot('))
        self.assertIn('![previewOutcome[@"token"] isEqual:token]', body(source, 'BOOL PMDoorAckPreviewOutcome('))
        self.assertNotIn('publishPreviewOutcome', body(source, 'void PMDoorAbandon('))
        self.assertIn('if(playing || pending || replay)PMDoorDiscardPreviewOutcome()', body(source, 'void PMDoorAbandon('))
        gameplay = (SOURCES / 'PMDoorGameplay.inc').read_text('utf8')
        self.assertLess(body(gameplay, 'void finishBoundDoor(').index('releaseDoorBinding()'),
                        body(gameplay, 'void finishBoundDoor(').index('PMDoorFinish(clear)'))
        abandon = body(gameplay, 'void abandonBoundDoor(')
        self.assertLess(abandon.index('if(!doorProgress)return'), abandon.index('PMDoorAbandon()'))

    def test_preview_native_save_latch_outlives_finish_failure_and_result(self):
        backend = (SOURCES / 'PMHookBackend.mm').read_text('utf-8-sig')
        bind = body(backend, 'bool bindDoor(')
        self.assertIn('if(PMDoorPlayingPreview())guard.store(true)', bind)
        begin = body(backend, 'void begin(P p)')
        self.assertIn('PMDoorPlayingPreview()){attempt->excludeRecords();guard.store(true);}', begin)
        for signature in ('void onRecord(', 'void onSetRecord(', 'void onRanking(', 'void onDelete(',
                          'void saveInt(', 'void saveBool(', 'void saveFloat(', 'void saveString(', 'void onSaveDate('):
            self.assertIn('guard.load()', body(backend, signature))
        for signature in ('void onDestroy(', 'P onResultStart(', 'bool onResultMove('):
            self.assertNotIn('guard.store(false)', body(backend, signature))
        native = (SOURCES / 'PMSongInterruptionGameplay.inc').read_text('utf8')
        self.assertIn('attempt->excludeRecords()', body(native, 'void protect('))
        # Reading the Lua state keeps the existing persisted-key mapping.
        vm = (ROOT / 'PhiMod/Core/PMChapterChallenge.inc').read_text('utf8')
        history = body(vm, 'static void readChallengeHistory(')
        self.assertIn('"door.%s.clear"', history)
        self.assertIn('"door.%s.fail"', history)

    def test_retail_d321_saves_before_terminal_dialog_without_normal_result(self):
        binary = Path(os.environ.get('PHIGROS_404_ANALYSIS', 'G:/phimod项目/Phigros_4.0.4.ipa/analysis')) / 'UnityFramework'
        if not binary.is_file():
            self.skipTest('local retail 4.0.4 unavailable')
        from capstone import Cs, CS_ARCH_ARM64, CS_MODE_ARM
        decoder = Cs(CS_ARCH_ARM64, CS_MODE_ARM)
        # Actual DestructAnimation.MoveNext: own record/unlocks, disk flush, dialog.
        calls = {0x14bf21c: 0x14a2450, 0x14bf25c: 0x14a6788, 0x14bf290: 0x14a69a8,
                 0x14bf348: 0x14b0410, 0x14bf584: 0x3972084, 0x14bf624: 0x1527ba8}
        with binary.open('rb') as stream:
            for address, target in calls.items():
                stream.seek(address)
                instruction = next(decoder.disasm(stream.read(4), address))
                self.assertEqual((instruction.mnemonic, instruction.op_str), ('bl', '#' + hex(target)))


if __name__ == '__main__':
    unittest.main(verbosity=2)
