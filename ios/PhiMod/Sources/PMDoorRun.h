#pragma once
#import <Foundation/Foundation.h>
BOOL PMDoorArm(NSString *chapter,NSString *door,NSString *group,int slot,NSString *chart,double hp,NSArray<NSNumber*> *delta);
BOOL PMDoorBeginTrack(NSString *group,int slot,double *hp,double delta[4]);
BOOL PMDoorBeginExactTrack(NSString *group,int slot,NSString *chart,double *hp,double delta[4]);
BOOL PMDoorActive(void);
BOOL PMDoorSetPendingNoPause(BOOL value);
BOOL PMDoorPlayingNoPause(void);
// Single-song trial; suppresses outcome persistence without altering HP/judgment.
BOOL PMDoorSetPendingPreview(BOOL value);
BOOL PMDoorPlayingPreview(void);
// Checked non-HP launch; consumes a one-shot identity without creating a door run.
BOOL PMDoorArmReplay(NSString *group,int slot,NSString *chart);
BOOL PMDoorConsumeReplay(NSString *group,int slot,NSString *chart);
BOOL PMDoorReplayPending(void);
// Internal exact-launch latch, set automatically by an opted-in interruption Arm.
// Prevents ordinary result fallback even if native Start never binds the UI owner.
BOOL PMDoorSetPendingTerminal(NSString *chart,int slot);
void PMDoorFinish(BOOL clear);
// Verified terminal presentation only; final/single leg, same writer, drained before quit.
// YES means the outcome was consumed (preview included), not a disk-success receipt.
BOOL PMDoorFinishTerminal(void);
// Thread-safe ephemeral return event, NEVER progress/revisions/first-clear flags.
// Immutable {chapter:NSString, door:NSString, clear:NSNumber(BOOL), token:NSNumber}.
// Only a preview finish (clear or HP failure) issues it, never abandon/early exit.
// Program workers may peek without consuming. Coordinator must confirm a real
// gameplay return and ack ONLY after arrived/revealed succeeds. Ordinary entry
// must discard; do not infer return merely from presence. Next launch retires it.
NSDictionary *PMDoorPreviewOutcomeSnapshot(NSString *chapter);
BOOL PMDoorAckPreviewOutcome(NSNumber *token);
void PMDoorDiscardPreviewOutcome(void);
// Use the same outcome writer and barrier for an independently verified native course.
void PMDoorRecordCourseOutcome(NSString *chapter, NSString *door, int launchedTier, BOOL clear);
// No-op abandon after Finish preserves its unacked preview return event.
void PMDoorAbandon(void);
void PMDoorCancelPending(void);
void PMDoorProgressBarrier(void);
