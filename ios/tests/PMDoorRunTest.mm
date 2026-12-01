#import "../PhiMod/Sources/PMDiagnostics.h"
#import "../PhiMod/Sources/PMDoorRun.h"
#import "../PhiMod/Sources/PMOSAuthorProgress.h"
#include <climits>
#include <cstdio>
#include <cstdlib>
#include <thread>
#include <chrono>
#include <initializer_list>

#ifndef PMDOOR_RUN_HOST_TEST
#error Build the door run test and implementation with PMDOOR_RUN_HOST_TEST.
#endif

#define CHECK(...) do { if (!(__VA_ARGS__)) { std::fprintf(stderr, "line %d: %s\n", __LINE__, #__VA_ARGS__); std::abort(); } } while (0)

static NSString *testRoot;
NSString *PMDoorRunTestRoot(void) { return testRoot; }
void PMDiagnosticsWrite(const char *message) {
    std::fprintf(stderr, "Unexpected door diagnostic: %s\n", message);
    std::abort();
}

static void arm() {
    CHECK(PMDoorArm(@"chapter", @"gate", @"song", 2, @"chart-IN", 10.5, @[@1, @0, @(-2.5), @(-4)]));
    CHECK(!PMDoorActive());
}

static void begin() {
    arm();
    double hp = 0, delta[4] = {};
    CHECK(PMDoorBeginExactTrack(@"song", 2, @"chart-IN", &hp, delta));
    CHECK(PMDoorActive());
    CHECK(hp == 10.5 && delta[0] == 1 && delta[1] == 0 && delta[2] == -2.5 && delta[3] == -4);
}

static void expectProgress(int failures, int cleared) {
    // Read through a fresh store after the real queue barrier. Progress I/O requires a worker.
    PMDoorProgressBarrier();
    std::thread reader([=] { @autoreleasepool {
        PMOSAuthorProgress *store = [[PMOSAuthorProgress alloc] initWithRoot:testRoot chapter:@"chapter"];
        int value = -1;
        CHECK([store readKey:@"door.gate.fail" value:&value] && value == failures);
        CHECK([store readKey:@"door.gate.clear" value:&value] && value == cleared);
        CHECK([store readKey:@"door.gate.new" value:&value] && value == cleared);
    }});
    reader.join();
}

// Inspect the complete chapter from a fresh disk-backed store. An unexpected key
// (including score, fail, new or a counter on the wrong door) fails the check.
static void expectChapter(NSString *chapter, NSDictionary *expected) {
    PMDoorProgressBarrier();
    std::thread([=] { @autoreleasepool {
        auto store = [[PMOSAuthorProgress alloc] initWithRoot:testRoot chapter:chapter];
        CHECK([[store snapshotValues] isEqualToDictionary:expected]);
    }}).join();
}

static void testAttempts() {
    NSString *chapter = @"attempts";
    auto armDoor = [&](NSString *door) {
        CHECK(PMDoorArm(chapter, door, @"song", 2, @"chart-IN", 1, @[@0,@0,@0,@0]));
    };
    auto awake = [](NSString *chart) {
        double hp, delta[4];
        return PMDoorBeginExactTrack(@"song", 2, chart, &hp, delta);
    };
    auto optIn = [&] {
        armDoor(@"gate");
        CHECK(PMDoorSetPendingCountAttempt(YES));
    };
    uint64_t before = PMOSChapterProgressRevision(chapter);
    CHECK(!PMDoorSetPendingCountAttempt(YES));
    NSString *maxID = [@"x" stringByPaddingToLength:52 withString:@"x" startingAtIndex:0];
    armDoor([maxID stringByAppendingString:@"x"]); CHECK(!PMDoorSetPendingCountAttempt(YES));
    CHECK(PMDoorSetPendingCountAttempt(NO)); PMDoorCancelPending();
    armDoor(maxID); CHECK(PMDoorSetPendingCountAttempt(YES)); PMDoorCancelPending();
    optIn(); CHECK(!PMDoorCommitStartedAttempt()); PMDoorCancelPending();
    CHECK(!awake(@"chart-IN"));
    optIn(); CHECK(!awake(@"wrong-chart")); CHECK(!PMDoorCommitStartedAttempt());
    optIn(); CHECK(awake(@"chart-IN")); PMDoorAbandon(); CHECK(!PMDoorCommitStartedAttempt());
    optIn(); CHECK(PMDoorSetPendingCountAttempt(NO)); CHECK(awake(@"chart-IN"));
    CHECK(!PMDoorCommitStartedAttempt()); PMDoorAbandon();
    optIn(); armDoor(@"replacement"); CHECK(awake(@"chart-IN"));
    CHECK(!PMDoorCommitStartedAttempt()); PMDoorAbandon();
    CHECK(PMDoorArmReplay(@"song", 2, @"chart-IN")); CHECK(PMDoorConsumeReplay(@"song", 2, @"chart-IN"));
    CHECK(!PMDoorCommitStartedAttempt()); PMDoorFinish(YES);
    for (BOOL clear : {YES,NO}) {
        optIn(); CHECK(PMDoorSetPendingPreview(YES)); CHECK(awake(@"chart-IN"));
        CHECK(!PMDoorCommitStartedAttempt()); PMDoorFinish(clear);
    }
    expectChapter(chapter, @{});
    CHECK(PMOSChapterProgressRevision(chapter) == before);

    // Exact Awake alone is not a counted start. Preserve the ordinary clear/new outcome.
    CHECK(PMDoorArm(@"unstarted", @"gate", @"song", 2, @"chart-IN", 1, @[@0,@0,@0,@0]));
    CHECK(PMDoorSetPendingCountAttempt(YES)); CHECK(awake(@"chart-IN")); PMDoorFinish(YES);
    expectChapter(@"unstarted", @{@"door.gate.clear":@1, @"door.gate.new":@1});

    optIn(); CHECK(awake(@"chart-IN"));
    CHECK(!PMDoorSetPendingCountAttempt(YES));
    std::thread([] { @autoreleasepool { CHECK(!PMDoorCommitStartedAttempt()); }}).join();
    CHECK(PMDoorCommitStartedAttempt()); CHECK(!PMDoorCommitStartedAttempt()); PMDoorAbandon();
    expectChapter(chapter, @{@"door.gate.starts":@1});
    optIn(); CHECK(awake(@"chart-IN")); CHECK(PMDoorCommitStartedAttempt()); PMDoorFinish(NO);
    std::thread([] { @autoreleasepool { PMDoorProgressBarrier(); }}).join();
    before = PMOSChapterProgressRevision(chapter);
    for (int i = 0; i < 2; ++i) {
        optIn(); CHECK(awake(@"chart-IN")); CHECK(PMDoorCommitStartedAttempt());
        PMDoorFinish(YES); PMDoorFinish(YES); CHECK(!PMDoorCommitStartedAttempt());
    }
    expectChapter(chapter, @{@"door.gate.starts":@4, @"door.gate.wins":@2, @"door.gate.fail":@1,
                             @"door.gate.clear":@1, @"door.gate.new":@1});
    CHECK(PMOSChapterProgressRevision(chapter) > before);
    expectChapter(@"foreign-attempts", @{});

    // The store uses signed int32. A consumed first-clear return stays consumed.
    std::thread([=] { @autoreleasepool {
        auto store = [[PMOSAuthorProgress alloc] initWithRoot:testRoot chapter:chapter];
        CHECK([store commitValues:@{@"door.gate.starts":@(INT_MAX), @"door.gate.wins":@(INT_MAX),
                                    @"door.gate.new":@0, @"score":@123}]);
    }}).join();
    before = PMOSChapterProgressRevision(chapter);
    optIn(); CHECK(awake(@"chart-IN")); CHECK(PMDoorCommitStartedAttempt()); PMDoorFinish(YES);
    expectChapter(chapter, @{@"door.gate.starts":@(INT_MAX), @"door.gate.wins":@(INT_MAX), @"door.gate.fail":@1,
                             @"door.gate.clear":@1, @"door.gate.new":@0, @"score":@123});
    CHECK(PMOSChapterProgressRevision(chapter) == before);
}

int main() {
    @autoreleasepool {
        testRoot = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        testAttempts();
        // A legacy chapter with only two free keys can still commit its first clear atomically.
        NSMutableDictionary *full = [NSMutableDictionary new];
        for (int i=0; i<510; ++i) full[[NSString stringWithFormat:@"old.%d",i]] = @1;
        std::thread([=] { @autoreleasepool {
            auto store=[[PMOSAuthorProgress alloc] initWithRoot:testRoot chapter:@"near-limit"];
            CHECK([store commitValues:full]);
        }}).join();
        CHECK(PMDoorArm(@"near-limit", @"gate", @"song", 2, @"chart-IN", 1, @[@0,@0,@0,@0]));
        double legacyHP, legacyDelta[4];
        CHECK(PMDoorBeginExactTrack(@"song",2,@"chart-IN",&legacyHP,legacyDelta)); PMDoorFinish(YES);
        full[@"door.gate.clear"]=@1; full[@"door.gate.new"]=@1;
        expectChapter(@"near-limit", full);
        double hp = 0, delta[4] = {};
        CHECK(!PMOSCachedChapterFlag(testRoot,1,@"chapter",@"door.gate.clear"));
        // A full preview win/loss runs HP but never enqueues a persistent result.
        CHECK(!PMDoorSetPendingPreview(YES));
        for(BOOL clear : {YES,NO}) {
            arm();CHECK(PMDoorSetPendingPreview(YES));CHECK(PMDoorSetPendingNoPause(YES));
            CHECK(PMDoorBeginExactTrack(@"song",2,@"chart-IN",&hp,delta));
            CHECK(PMDoorPlayingPreview() && PMDoorPlayingNoPause() && hp==10.5 && delta[2]==-2.5);
            auto before=PMOSAuthorProgressRevision();PMDoorFinish(clear);PMDoorFinish(clear);
            PMDoorProgressBarrier();CHECK(PMOSAuthorProgressRevision()==before);expectProgress(0,0);
            CHECK(!PMDoorPlayingPreview());
            CHECK(!PMDoorPreviewOutcomeSnapshot(@"foreign"));
            NSDictionary *outcome=PMDoorPreviewOutcomeSnapshot(@"chapter");
            // Both ordinary clear and HP fail have consumed playing before scene
            // teardown. Repeated direct cleanup cannot erase the return event.
            PMDoorAbandon();PMDoorAbandon();
            CHECK([PMDoorPreviewOutcomeSnapshot(@"chapter") isEqual:outcome]);
            CHECK(PMOSAuthorProgressRevision()==before);
            CHECK([outcome[@"chapter"] isEqual:@"chapter"] && [outcome[@"door"] isEqual:@"gate"]);
            CHECK([outcome[@"clear"] boolValue]==clear);
            // Worker preloads do not consume; only the matching arrived ack does.
            std::thread([&]{ @autoreleasepool {
                CHECK([PMDoorPreviewOutcomeSnapshot(@"chapter") isEqual:outcome]);
                CHECK(!PMDoorAckPreviewOutcome(@0));
            }}).join();
            CHECK(PMDoorAckPreviewOutcome(outcome[@"token"]));
            CHECK(!PMDoorAckPreviewOutcome(outcome[@"token"]));
            CHECK(!PMDoorPreviewOutcomeSnapshot(@"chapter"));
        }
        arm();CHECK(PMDoorSetPendingPreview(YES));PMDoorCancelPending();
        arm();CHECK(!PMDoorBeginExactTrack(@"song",2,@"other",&hp,delta));CHECK(!PMDoorPlayingPreview());

        arm();
        CHECK(!PMDoorBeginExactTrack(@"song", 2, @"chart-AT", &hp, delta));
        CHECK(!PMDoorActive());
        PMDoorFinish(NO);
        expectProgress(0, 0);

        arm();
        PMDoorAbandon();
        CHECK(!PMDoorBeginExactTrack(@"song", 2, @"chart-IN", &hp, delta));
        begin();
        PMDoorAbandon();
        CHECK(!PMDoorActive());
        PMDoorFinish(YES);
        PMDoorFinish(NO);
        expectProgress(0, 0);

        begin();
        PMDoorFinish(NO);
        CHECK(!PMDoorActive());
        PMDoorFinish(NO);
        expectProgress(1, 0);
        CHECK(!PMOSCachedChapterFlag(testRoot,1,@"chapter",@"door.gate.clear"));

        begin();
        PMDoorFinish(YES);
        expectProgress(1, 1);

        CHECK(PMOSCachedChapterFlag(testRoot,1,@"chapter",@"door.gate.clear"));
        CHECK(!PMOSCachedChapterFlag(testRoot,1,@"chapter",@"door.Gate.clear"));
        CHECK(!PMOSCachedChapterFlag(testRoot,1,@"otherChapter",@"door.gate.clear"));
        // A new library revision must reload the persisted flag on a worker.
        CHECK(!PMOSCachedChapterFlag(testRoot,2,@"chapter",@"door.gate.clear"));
        for (int i=0; i<200 && !PMOSCachedChapterFlag(testRoot,2,@"chapter",@"door.gate.clear"); ++i)
            std::this_thread::sleep_for(std::chrono::milliseconds(10));
        CHECK(PMOSCachedChapterFlag(testRoot,2,@"chapter",@"door.gate.clear"));
        // The replay token matches once and has no outcome owner. Native
        // cancellation or a different chart must never affect the next play.
        CHECK(PMDoorArmReplay(@"song",3,@"AT-extra"));
        CHECK(!PMDoorConsumeReplay(@"song",3,@"other-extra")&&!PMDoorReplayPending());
        CHECK(PMDoorArmReplay(@"song",3,@"AT-extra"));PMDoorCancelPending();
        CHECK(!PMDoorConsumeReplay(@"song",3,@"AT-extra"));
        CHECK(PMDoorArmReplay(@"song",3,@"AT-extra"));CHECK(PMDoorConsumeReplay(@"song",3,@"AT-extra"));
        CHECK(!PMDoorActive()&&!PMDoorConsumeReplay(@"song",3,@"AT-extra"));
        PMDoorFinish(YES);PMDoorFinish(NO);expectProgress(1,1);
        arm();CHECK(PMDoorSetPendingNoPause(YES));
        CHECK(PMDoorBeginExactTrack(@"song",2,@"chart-IN",&hp,delta)&&PMDoorPlayingNoPause());
        PMDoorAbandon();CHECK(!PMDoorPlayingNoPause());

        // Verified terminal completion has no ordinary levelOver/result callback.
        for(BOOL preview : {YES,NO}) {
            NSString *door=preview?@"vortexPreview":@"vortexTrial";
            CHECK(PMDoorArm(@"chapter",door,@"song2",2,@"vortex-IN",20,@[@0,@0,@0,@(-1)]));
            CHECK(PMDoorSetPendingPreview(preview));
            CHECK(!PMDoorSetPendingTerminal(@"foreign",2));
            CHECK(!PMDoorSetPendingTerminal(@"vortex-IN",3));
            CHECK(PMDoorSetPendingTerminal(@"vortex-IN",2));
            CHECK(PMDoorBeginExactTrack(@"song2",2,@"vortex-IN",&hp,delta));
            auto revision=PMOSAuthorProgressRevision();
            CHECK(PMDoorFinishTerminal());CHECK(!PMDoorFinishTerminal());
            CHECK(PMOSAuthorProgressRevision()==revision+(preview?0:1)); // Barrier is internal.
            std::thread([&]{ @autoreleasepool {
                auto store=[[PMOSAuthorProgress alloc]initWithRoot:testRoot chapter:@"chapter"];
                NSDictionary *v=[store snapshotValues];
                CHECK(!v[@"door.vortexPreview.clear"]&&!v[@"door.vortexPreview.new"]&&!v[@"door.vortexPreview.fail"]);
                CHECK(!v[@"door.vortexPreview.wins"] && !v[@"door.vortexPreview.starts"]);
                if(!preview)CHECK(!v[@"door.vortexTrial.wins"] && !v[@"door.vortexTrial.starts"] && [v[@"door.vortexTrial.clear"] intValue]==1 && [v[@"door.vortexTrial.new"] intValue]==1);
            }}).join();
            if(preview)CHECK([PMDoorPreviewOutcomeSnapshot(@"chapter")[@"clear"] boolValue]);
            else CHECK(!PMDoorPreviewOutcomeSnapshot(@"chapter"));
        }
        // Missing native binding cannot route an opted-in terminal through a
        // normal audio-end finish. Neither real progress nor preview event changes.
        for(BOOL preview : {YES,NO}) {
            CHECK(PMDoorArm(@"chapter",@"brokenTerminal",@"song2",2,@"vortex-IN",20,@[@0,@0,@0,@(-1)]));
            CHECK(PMDoorSetPendingPreview(preview));CHECK(PMDoorSetPendingTerminal(@"vortex-IN",2));
            CHECK(PMDoorBeginExactTrack(@"song2",2,@"vortex-IN",&hp,delta));
            auto revision=PMOSAuthorProgressRevision();PMDoorFinish(YES);PMDoorProgressBarrier();
            CHECK(PMOSAuthorProgressRevision()==revision && !PMDoorPreviewOutcomeSnapshot(@"chapter"));
        }
        begin();CHECK(!PMDoorFinishTerminal());PMDoorAbandon(); // Default-false cannot call terminal writer.
        // A pure-black preview clear/fail event is ephemeral, retired on ordinary
        // reentry (explicit discard), abandonment or the next accepted launch.
        for(BOOL clear : {YES,NO}) {
            CHECK(PMDoorArm(@"chapter",@"pandoraPreview",@"black",2,@"black-IN",20,@[@0,@0,@0,@(-1)]));
            CHECK(PMDoorSetPendingPreview(YES));
            CHECK(PMDoorBeginExactTrack(@"black",2,@"black-IN",&hp,delta));
            auto revision=PMOSAuthorProgressRevision();PMDoorFinish(clear);PMDoorProgressBarrier();
            CHECK(PMOSAuthorProgressRevision()==revision);
            PMDoorDiscardPreviewOutcome();CHECK(!PMDoorPreviewOutcomeSnapshot(@"chapter"));
        }
        // Late ack from a preloaded return cannot erase a newer outcome.
        NSNumber *oldToken=nil;
        for(int i=0;i<2;++i){
            arm();CHECK(PMDoorSetPendingPreview(YES));
            CHECK(PMDoorBeginExactTrack(@"song",2,@"chart-IN",&hp,delta));
            CHECK(!PMDoorPreviewOutcomeSnapshot(@"chapter"));PMDoorFinish(YES);
            NSDictionary *snapshot=PMDoorPreviewOutcomeSnapshot(@"chapter");
            if(oldToken){CHECK(!PMDoorAckPreviewOutcome(oldToken));CHECK(PMDoorPreviewOutcomeSnapshot(@"chapter"));}
            oldToken=snapshot[@"token"];
        }
        begin();PMDoorAbandon();CHECK(!PMDoorPreviewOutcomeSnapshot(@"chapter"));
        // Enqueue distinct failed replays back to back, then drain once before reading.
        constexpr int replays = 8;
        for (int i = 0; i < replays; ++i) {
            begin();
            PMDoorFinish(NO);
        }
        expectProgress(1 + replays, 1);
        // Upgrading a legacy save must not retroactively enqueue a first-clear
        // return scene for a gate that was already clear before this feature.
        std::thread([] { @autoreleasepool {
            auto store=[[PMOSAuthorProgress alloc]initWithRoot:testRoot chapter:@"chapter"];
            CHECK([store commitValues:@{@"door.legacy.clear":@1}]);
        }}).join();
        CHECK(PMDoorArm(@"chapter",@"legacy",@"song",2,@"chart-IN",1,@[@0,@0,@0,@0]));
        CHECK(PMDoorBeginExactTrack(@"song",2,@"chart-IN",&hp,delta));PMDoorFinish(YES);PMDoorProgressBarrier();
        std::thread([] { @autoreleasepool {
            auto store=[[PMOSAuthorProgress alloc]initWithRoot:testRoot chapter:@"chapter"];
            int value=-1;CHECK([store readKey:@"door.legacy.new" value:&value] && value==0);
            NSDictionary *v=[store snapshotValues];
            CHECK(v && !v[@"door.legacy.wins"] && !v[@"door.legacy.starts"]);
        }}).join();
        // An ordinary door never owns the chapter LIFE ladder. Verify course
        // outcomes change a single revision even when all three keys change.
        uint64_t revision=PMOSAuthorProgressRevision();
        PMDoorRecordCourseOutcome(@"chapter",@"course",1,NO);
        PMDoorProgressBarrier();CHECK(PMOSAuthorProgressRevision()==revision+1);
        std::thread([&]{ @autoreleasepool {
            auto store=[[PMOSAuthorProgress alloc]initWithRoot:testRoot chapter:@"chapter"];
            NSDictionary *v=[store snapshotValues];
            CHECK([v[@"life.ceiling"] intValue]==2 && [v[@"life.choice"] intValue]==3);
            CHECK([v[@"door.course.fail"] intValue]==1 && !v[@"door.course.clear"]);
            // User changed the selection since launch. A result on tier 2
            // must use that launch tier, while preserving a valid lower choice.
            CHECK([store commitValues:@{@"life.choice":@1}]);
        }}).join();
        revision=PMOSAuthorProgressRevision();
        PMDoorRecordCourseOutcome(@"chapter",@"course",2,YES);
        PMDoorProgressBarrier();CHECK(PMOSAuthorProgressRevision()==revision+1);
        std::thread([&]{ @autoreleasepool {
            auto store=[[PMOSAuthorProgress alloc]initWithRoot:testRoot chapter:@"chapter"];
            NSDictionary *v=[store snapshotValues];
            CHECK([v[@"life.ceiling"] intValue]==1 && [v[@"life.choice"] intValue]==1);
            CHECK(!v[@"door.course.wins"] && !v[@"door.course.starts"]);
            CHECK([v[@"door.course.clear"] intValue]==1 && [v[@"door.course.fail"] intValue]==1);
            auto other=[[PMOSAuthorProgress alloc]initWithRoot:testRoot chapter:@"other"];
            CHECK([other snapshotValues].count==0);
        }}).join();
        CHECK([NSFileManager.defaultManager removeItemAtPath:testRoot error:nullptr]);
    }
    std::puts("door run lifecycle tests passed");
    return 0;
}
