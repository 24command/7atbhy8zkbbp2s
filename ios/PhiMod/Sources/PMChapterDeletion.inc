// Included inside PMContentStore after PMTrashStore.inc.
- (BOOL)stageChapterPath:(NSString *)path type:(mode_t)type inFolder:(NSString *)folder
                   moved:(NSMutableArray *)moved error:(NSError **)error {
    BOOL exists = NO;
    if (!PMDeletionCheck(self.root, path, type, YES, &exists, error)) return NO;
    if (!exists) return YES;
    NSString *to = [folder stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    if (![NSFileManager.defaultManager moveItemAtPath:path toPath:to error:error]) return NO;
    [moved addObject:@{@"from":path, @"to":to}];
    return YES;
}

- (BOOL)removeChapter:(NSString *)identifier trashOwnedSongs:(BOOL)trashOwnedSongs error:(NSError **)error {
    @synchronized (self) {
        NSMutableDictionary *db = [[self snapshot] mutableCopy];
        NSMutableDictionary *target = nil, *local = nil;
        NSMutableArray *owned = [NSMutableArray new];
        NSCountedSet *names = [NSCountedSet new];
        for (NSMutableDictionary *chapter in db[@"chapters"]) {
            [names addObject:[chapter[@"id"] lowercaseString]];
            if ([chapter[@"id"] isEqual:identifier]) target = chapter;
            if ([chapter[@"id"] isEqual:@"pm_local"]) local = chapter;
        }
        for (NSDictionary *song in db[@"songs"]) {
            [names addObject:[song[@"id"] lowercaseString]];
            if ([song[@"targetChapter"] isEqual:identifier]) [owned addObject:song];
        }
        BOOL (^canRemove)(NSString *) = ^BOOL(NSString *key) {
            if (!safeID(key)) return NO;
            NSString *name = key.lowercaseString;
            NSString *prefix = @"pm_official_";
            BOOL officialCover = [name hasPrefix:prefix] && name.length == prefix.length + 64 &&
                [[name substringFromIndex:prefix.length] rangeOfCharacterFromSet:
                    [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet]].location == NSNotFound;
            return [names countForObject:name] == 1 && ![name isEqual:@"pm_local"] &&
                   ![name isEqual:@"pm_avatar"] && !officialCover;
        };
        if (!target || !local || !canRemove(identifier)) {
            if (error) *error = err(@"Missing, protected or ambiguous custom chapter");
            return NO;
        }
        if (trashOwnedSongs) for (NSDictionary *song in owned) if (!canRemove(song[@"id"])) {
            if (error) *error = err(@"Invalid or ambiguous owned song ID");
            return NO;
        }
        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *stage = [self.root stringByAppendingPathComponent:[@".delete-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        if (!PMDeletionCheck(self.root, stage, S_IFDIR, YES, nullptr, error) ||
            ![fm createDirectoryAtPath:stage withIntermediateDirectories:NO attributes:nil error:error]) return NO;
        NSMutableArray *moved = [NSMutableArray new];
        __block NSError *failure = nil;
        __block BOOL rolledBack = YES;
        PMOSAuthorProgress *progress = [[PMOSAuthorProgress alloc] initWithRoot:self.root chapter:identifier];
        NSError *progressError = nil;
        __block NSError *checkpointError = nil;
        BOOL committed = [progress withDeletionLock:^BOOL(NSString *plist) {
            return PMOSWithChapterCheckpoint(self.root, identifier, &checkpointError, ^BOOL(NSString *checkpoint) {
                BOOL ok = [self stageChapterPath:PMAssetPath(self.root, @"chapters", identifier) type:S_IFDIR inFolder:stage moved:moved error:&failure] &&
                          [self stageChapterPath:PMAssetPath(self.root, nil, identifier) type:S_IFDIR inFolder:stage moved:moved error:&failure] &&
                          [self stageChapterPath:plist type:S_IFREG inFolder:stage moved:moved error:&failure] &&
                          (!checkpoint || [self stageChapterPath:checkpoint type:S_IFREG inFolder:stage moved:moved error:&failure]);
                for (NSMutableDictionary *song in owned) {
                    if (!ok) break;
                    if (trashOwnedSongs) ok = [self stageSong:song inLibrary:db moved:moved error:&failure];
                    else {
                        song[@"targetChapter"] = @"pm_local";
                        if (!local[@"songs"]) local[@"songs"] = [NSMutableArray new];
                        if (![local[@"songs"] containsObject:song[@"id"]]) [local[@"songs"] addObject:song[@"id"]];
                    }
                }
                if (ok) {
                    [db[@"chapters"] removeObject:target];
                    [db[@"hiddenChapters"] removeObject:identifier];
                    [db[@"chapterOverrides"] removeObjectForKey:identifier];
                    NSMutableDictionary *moves = db[@"officialMoves"];
                    [moves removeObjectsForKeys:[moves allKeysForObject:identifier]];
                    for (NSMutableDictionary *chapter in db[@"chapters"]) if ([chapter[@"before"] isEqual:identifier])
                        [chapter removeObjectForKey:@"before"];
                    ok = [self commit:db error:&failure];
                }
                if (!ok) rolledBack = [self rollbackDeletionMoves:moved error:&failure];
                return ok;
            });
        } error:&progressError];
        if (committed) {
            [NSUserDefaults.standardUserDefaults removeObjectForKey:pmchapterface::storageKey(identifier)];
        }
        NSError *cleanup = nil;
        if (rolledBack && ![fm removeItemAtPath:stage error:&cleanup]) {
            NSString *result = committed ? @"Chapter deleted" : (failure ?: checkpointError ?: progressError).localizedDescription;
            if (error) *error = err([NSString stringWithFormat:@"%@. Could not clear staged files at %@: %@",result,stage,cleanup.localizedDescription]);
            return NO;
        }
        if (!committed && error) *error = failure ?: checkpointError ?: progressError ?: err(@"Chapter deletion failed");
        return committed;
    }
}
