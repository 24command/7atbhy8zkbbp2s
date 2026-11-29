"""Source contracts and extracted C++ policy tests, not an IL2CPP/device test."""
import re
import tempfile
import unittest
from pathlib import Path

from test_native_os_transition_support import compile_cpp, run_cpp

SRC = Path(__file__).resolve().parents[1] / 'PhiMod/Sources'
ROWS = (SRC / 'PMNativeOSRows.inc').read_text('utf-8-sig')
HEADER = (SRC / 'PMNativeOSRows.hpp').read_text('utf-8-sig')
CONTENT = (SRC / 'PMContentRuntime.mm').read_text('utf-8-sig')
COORD = (SRC / 'PMNativeOSCoordinator.mm').read_text('utf-8-sig')
PROGRAM = (SRC / 'PMNativeOSProgram.mm').read_text('utf-8-sig')
CHECK = CONTENT.split('static BOOL checkedSong(', 1)[1].split('static BOOL startCheckpointSong(', 1)[0]
OPTIONS = COORD.split('NSArray *options(', 1)[1].split('void discardHandoff(', 1)[0]
PREPARE = ROWS.split('bool prepare(', 1)[1].split('Start resolveStart(', 1)[0]
RESOLVE = ROWS.split('Start resolveStart(', 1)[1].split('bool lookup(', 1)[0]


class ChallengeAccessTests(unittest.TestCase):
    def test_only_unlocked_lua_challenge_options_grant_access(self):
        self.assertIn('row[@"lockedChallenge"] = @(challenge.state == PMOSChallengeLocked);', PROGRAM)
        self.assertIn('[card[@"challengeID"] length]&&![card[@"lockedChallenge"] boolValue]', OPTIONS)
        self.assertNotIn('@"preview"', OPTIONS)  # preview and final have the same authority
        self.assertIn('NSMutableDictionary *copy=[choice mutableCopy]', OPTIONS)
        self.assertIn('copy[@"challengeAccess"]=@(challengeAccess)', OPTIONS)
        self.assertIn('[scoped addObject:[copy copy]]', OPTIONS)
        self.assertIn('all=[scoped copy]', OPTIONS)
        self.assertNotIn('choice[@"challengeAccess"]=', OPTIONS)
        entry = COORD.split('NSDictionary *entry(', 1)[1].split('NSDictionary *songPresentation(', 1)[0]
        self.assertIn('return [e copy]', entry)
        self.assertNotIn('challengeAccess', entry)

    def test_permissions_reach_each_lookup_and_both_start_checks(self):
        self.assertEqual(HEADER.count('bool challengeAccess=false'), 2)
        self.assertIn('bool resolveSiblings=false,bool challengeAccess=false', CHECK)
        self.assertIn('out,[e[@"challengeAccess"] boolValue])', COORD)
        for runtime in ('r', 'gameRuntime'):
            self.assertIn(f'rows::resolveStart({runtime},sid,diff,challengeAccess)', COORD)
        self.assertIn('key(sid,diff,challengeAccess)', PREPARE)
        self.assertIn('key(sid,diff,challengeAccess)', RESOLVE)
        self.assertIn('key(sid,difficulty,challengeAccess)', ROWS.split('bool lookup(', 1)[1])
        self.assertIn('},true,challengeAccess)', PREPARE)

    def test_direct_start_keeps_the_same_scoped_option_as_detail(self):
        show=COORD.split('void showDetail(',1)[1].split('void scheduleUnlock(',1)[0]
        self.assertIn('NSDictionary *e = options(card).firstObject;',show)
        self.assertIn('playSelection(*game,card,e)',show)
        self.assertNotIn('NSDictionary *e = entry(card);',show)

    def test_only_exact_local_member_can_get_authorized_private_snapshot(self):
        for gate in ('challengeAccess&&collect&&resolveSiblings&&authored',
                     '[authored[@"id"] isEqualToString:installedID]',
                     '[authored[@"targetChapter"] isEqualToString:chapter]'):
            self.assertIn(gate, CHECK)
        self.assertIn('[chart[@"id"] isEqualToString:sid]', PREPARE)
        self.assertIn('[chart[@"targetChapter"] isEqualToString:chapter]', PREPARE)
        self.assertIn('snapshot(*staging,row,song,slot,chart,group,authorized)', PREPARE)
        self.assertIn('if(!challengeAccess&&!r.unbox<bool>(r.call(original,"get_Unlocked")))return {};', ROWS)
        self.assertIn('r.put(row.get(),"<Unlocked>k__BackingField",true)', ROWS)
        self.assertNotIn('r.put(original,', ROWS)
        self.assertNotIn('r.put(song,', ROWS)

    def test_official_locks_and_ordinary_checks_remain(self):
        self.assertLess(CHECK.index('checkpointOfficialOpen(r,song,official,slot)'),
                        CHECK.index('const bool authorized='))
        self.assertIn('if(!authorized&&!pmunlock::courseMemberOpen(r,group,authored,!resolveSiblings))return NO;', CHECK)
        self.assertIn('if(official && !pmcontent::checkpointOfficialGroupOpen(', RESOLVE)
        self.assertIn('!saved.challengeAccess&&!pmunlock::courseMemberOpen(r,saved.group,saved.chart,false)', RESOLVE)
        ordinary = CHECK.split('return collect(', 1)[1]
        self.assertIn('!r.unbox<bool>(r.call(item,"get_Unlocked"))', ordinary)
        self.assertNotIn('challengeAccess', ordinary)

    def test_authority_expires_and_rechecks_exact_id_without_writes(self):
        for check in ('batch==current', 'applied==current->revision',
                      'shared.revision==current->revision',
                      'saved.challengeAccess&&(!challengeAccess||![saved.chart[@"id"] isEqualToString:sid])'):
            self.assertIn(check, RESOLVE)
        self.assertIn('auto old=std::move(batch)', ROWS)
        self.assertLess(PREPARE.index('release();'), PREPARE.index('std::make_shared<Batch>'))
        for forbidden in ('PMUnlockProgress', '[progress open:', 'SaveManagement', 'PMOSSet', 'mainlineUnlock",true'):
            self.assertNotIn(forbidden, ROWS)

    def test_extracted_policy_and_permission_key_isolation(self):
        key_type = re.search(r'using Key=[^;]+;', ROWS)[0]
        authority = re.search(r'const bool authorized=([^;]+);', CHECK)[1]
        authority = authority.replace('[authored[@"id"] isEqualToString:installedID]', 'exactID')
        authority = authority.replace('[authored[@"targetChapter"] isEqualToString:chapter]', 'sameChapter')
        snapshot = re.search(r'if\((!challengeAccess[^\n]+)\)return \{\};', ROWS)[1]
        snapshot = snapshot.replace('r.unbox<bool>(r.call(original,"get_Unlocked"))', 'rowUnlocked')
        metadata = re.search(r'if\((!authorized[^\n]+)\)return NO;', CHECK)[1]
        metadata = metadata.replace('pmunlock::courseMemberOpen(r,group,authored,!resolveSiblings)', 'metadataUnlocked')
        code = r"""
#include <cassert>
#include <map>
#include <string>
#include <tuple>
KEY_TYPE
bool authorized(bool challengeAccess,bool collect,bool resolveSiblings,bool authored,bool exactID,bool sameChapter){
    return AUTHORITY;
}
bool snapshotAllowed(bool challengeAccess,bool rowUnlocked){return !(SNAPSHOT);}
bool metadataAllowed(bool authorized,bool metadataUnlocked){return !(METADATA);}
int main(){
    for(int bits=0;bits<64;++bits)
        assert(authorized(bits&1,bits&2,bits&4,bits&8,bits&16,bits&32)==(bits==63));
    assert(snapshotAllowed(true,false));
    assert(!snapshotAllowed(false,false));
    assert(snapshotAllowed(false,true));
    assert(metadataAllowed(true,false));
    assert(!metadataAllowed(false,false));
    assert(metadataAllowed(false,true));
    // Preview/final may share their authorized exact member. Ordinary open
    // cannot find it, regardless of collection order or the same song/diff.
    const Key challenge{"song13","IN",true}, ordinary{"song13","IN",false};
    for(bool reverse:{false,true}){
        std::map<Key,int> rows;
        if(reverse)rows.emplace(ordinary,2);
        rows.emplace(challenge,1);
        if(!reverse)assert(rows.find(ordinary)==rows.end());
        rows.emplace(ordinary,2);
        assert(rows.size()==2 && rows.at(challenge)==1 && rows.at(ordinary)==2);
        assert(rows.find(Key{"song13","AT",true})==rows.end());
        assert(rows.find(Key{"song14","IN",true})==rows.end());
        rows.clear();assert(rows.empty());
    }
}
"""
        for name, value in [('KEY_TYPE', key_type), ('AUTHORITY', authority),
                            ('SNAPSHOT', snapshot), ('METADATA', metadata)]:
            code = code.replace(name, value)
        with tempfile.TemporaryDirectory(prefix='os-challenge-access-') as directory:
            run_cpp(self, compile_cpp(code, directory, 'challenge_access'))


if __name__ == '__main__':
    unittest.main()
