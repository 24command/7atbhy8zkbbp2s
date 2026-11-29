#pragma once
#import <Foundation/Foundation.h>
namespace pmbridge { struct Runtime; }
namespace pmnativeosrows {
struct Row { void *row=nullptr; int slot=-1; void *cover=nullptr; };
// Main thread. entries: songID, optional difficulty and challengeAccess (OS only).
// Challenge access is batch-scoped and never shared with ordinary lookup/start.
// Valid chapter snapshots can be empty. Unavailable entries are omitted.
// A changed content revision invalidates the batch, including subsequent lookups.
bool prepare(pmbridge::Runtime&,void *selector,NSString *chapter,NSArray<NSDictionary *> *entries);
// Borrowed until release or the next prepare. A null cover uses native official art.
bool lookup(NSString *installedID,NSString *difficulty,Row &out,bool challengeAccess=false);
// Main thread. Resolve immediately before arming the door or publishing info.
// A null info rejects the launch. On success, publish the borrowed managed
// LevelStartInfo before release/prepare drops the batch root.
struct Start {
    void *info=nullptr;
    NSString *group=nil;
    int slot=-1;
    NSString *chartID=nil;
};
Start resolveStart(pmbridge::Runtime&,NSString *sid,NSString *diff,bool challengeAccess=false);
void release();
}
