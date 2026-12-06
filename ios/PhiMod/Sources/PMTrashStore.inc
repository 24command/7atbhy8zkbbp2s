// Included inside PMContentStore implementation. Metadata travels with resources.
- (void)cleanupExports:(NSArray<NSURL*>*)urls{
 NSString*base=[[self.root stringByAppendingPathComponent:@"exports"]stringByResolvingSymlinksInPath];
 for(NSURL*url in urls){NSString*path=url.path.stringByResolvingSymlinksInPath;
  if([path.stringByDeletingLastPathComponent isEqualToString:base]&&[path.pathExtension.lowercaseString isEqualToString:@"zip"])[NSFileManager.defaultManager removeItemAtPath:path error:nil];
 }
}
- (NSString*)trashPath:(NSString*)token{
 if(![token isKindOfClass:NSString.class]||!token.length||![token isEqualToString:token.lastPathComponent]||[token isEqualToString:@"."]||[token isEqualToString:@".."])return nil;
 NSString *base = [self.root stringByAppendingPathComponent:@"trash"], *path = [base stringByAppendingPathComponent:token];
 return PMDeletionCheck(self.root,path,S_IFDIR,YES,nullptr,nil) ? path : nil;
}
- (NSArray<NSDictionary*>*)trashItems{ @synchronized(self){
 NSMutableArray*out=[NSMutableArray new];NSFileManager*f=NSFileManager.defaultManager;
 for(NSString*token in [f contentsOfDirectoryAtPath:[self.root stringByAppendingPathComponent:@"trash"] error:nil]){
  NSString*folder=[self trashPath:token];BOOL dir=NO;if(!folder||![f fileExistsAtPath:folder isDirectory:&dir]||!dir)continue;
  NSData*bytes=[NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"trash-entry.json"]];id meta=bytes?[NSJSONSerialization JSONObjectWithData:bytes options:NSJSONReadingMutableContainers error:nil]:nil;
  if(![meta isKindOfClass:NSDictionary.class]){
   meta=@{};
   // Old releases moved folders without metadata; recover exact identity from
   // the last library backup when available, never invent difficulty/conditions.
   NSData*backup=[NSData dataWithContentsOfFile:[self.root stringByAppendingPathComponent:@"library.backup.json"]];id old=backup?[NSJSONSerialization JSONObjectWithData:backup options:0 error:nil]:nil;
   for(NSDictionary*song in [old isKindOfClass:NSDictionary.class]?old[@"songs"]:@[])if([token hasPrefix:[song[@"id"]stringByAppendingString:@"-"]]){
    NSMutableArray*chapters=[NSMutableArray new];for(NSDictionary*c in old[@"chapters"])if([c[@"songs"]containsObject:song[@"id"]])[chapters addObject:c[@"id"]];meta=@{@"song":song,@"chapters":chapters};writeJSON(meta,[folder stringByAppendingPathComponent:@"trash-entry.json"],nil);break;
   }
  }
  NSMutableDictionary*entry=[meta mutableCopy];entry[@"token"]=token;entry[@"title"]=entry[@"song"][@"title"]?:token;
  entry[@"restorable"]=@([entry[@"song"]isKindOfClass:NSDictionary.class]&&safeID(entry[@"song"][@"id"]));[out addObject:entry];
 }
 return out;
}}
// All moves use a private library snapshot. Publish once, after every move succeeds.
- (BOOL)stageSong:(NSDictionary *)song inLibrary:(NSMutableDictionary *)db
            moved:(NSMutableArray *)moved error:(NSError **)error {
    NSString *songID = song[@"id"], *from = [self asset:songID];
    NSString *token = [songID stringByAppendingFormat:@"-%@", NSUUID.UUID.UUIDString];
    NSString *to = [self trashPath:token];
    if (!safeID(songID) || !to) {
        if (error) *error = err(@"Invalid song resource or trash folder");
        return NO;
    }
    if (!PMDeletionCheck(self.root, from, S_IFDIR, NO, nullptr, error)) return NO;
    NSString *sidecar = @"trash-entry.json";
    NSString *priorPath = [from stringByAppendingPathComponent:sidecar];
    BOOL exists = NO;
    if (!PMDeletionCheck(self.root, priorPath, S_IFREG, YES, &exists, error)) return NO;
    NSData *prior = exists ? [NSData dataWithContentsOfFile:priorPath options:0 error:error] : nil;
    if (exists && !prior) return NO;
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm moveItemAtPath:from toPath:to error:error]) return NO;
    NSMutableDictionary *move = [@{@"from":from, @"to":to} mutableCopy];
    [moved addObject:move];
    NSMutableArray *members = [NSMutableArray new], *overrideMembers = [NSMutableArray new];
    for (NSMutableDictionary *chapter in db[@"chapters"]) {
        if ([chapter[@"songs"] containsObject:songID]) {
            [members addObject:chapter[@"id"]];
            [chapter[@"songs"] removeObject:songID];
        }
    }
    for (NSString *key in db[@"chapterOverrides"]) {
        NSMutableArray *added = db[@"chapterOverrides"][key][@"addedSongs"];
        if ([added containsObject:songID]) { [overrideMembers addObject:key]; [added removeObject:songID]; }
    }
    NSMutableDictionary *choices = db[@"chartSelections"], *selections = [NSMutableDictionary new];
    for (NSString *key in choices.allKeys) if ([choices[key] isEqual:songID]) {
        selections[key] = songID;
        [choices removeObjectForKey:key];
    }
    NSDictionary *meta = @{@"song":song, @"chapters":members, @"overrideChapters":overrideMembers,
                           @"selections":selections, @"deletedAt":@(NSDate.timeIntervalSinceReferenceDate)};
    if (!writeJSON(meta, [to stringByAppendingPathComponent:sidecar], error)) return NO;
    move[@"priorMetadata"] = prior ?: (id)NSNull.null;
    [db[@"songs"] removeObject:song];
    return YES;
}

- (BOOL)rollbackDeletionMoves:(NSArray *)moved error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSError *first = nil;
    for (NSDictionary *move in moved.reverseObjectEnumerator) {
        NSError *failure = nil;
        if ([fm moveItemAtPath:move[@"to"] toPath:move[@"from"] error:&failure]) {
            NSString *path = [move[@"from"] stringByAppendingPathComponent:@"trash-entry.json"];
            id prior = move[@"priorMetadata"];
            if (prior == NSNull.null) [fm removeItemAtPath:path error:&failure];
            else if (prior) [(NSData *)prior writeToFile:path options:NSDataWritingAtomic error:&failure];
        }
        if (failure && !first) first = failure;
    }
    if (first && error) *error = err([NSString stringWithFormat:@"Deletion failed (%@). Rollback needs attention: %@",
                                      (*error).localizedDescription ?: @"unknown error", first.localizedDescription]);
    return !first;
}

- (BOOL)removeSongs:(NSArray<NSString*>*)identifiers error:(NSError**)error {
    @synchronized(self) {
        for (NSString *songID in identifiers) if (!safeID(songID)) { if (error) *error=err(@"Invalid chart ID"); return NO; }
        NSSet *wanted = [NSSet setWithArray:identifiers];
        NSMutableDictionary *db = [[self snapshot] mutableCopy];
        NSMutableArray *moved = [NSMutableArray new];
        for (NSDictionary *song in [db[@"songs"] copy]) if ([wanted containsObject:song[@"id"]]) {
            if (![self stageSong:song inLibrary:db moved:moved error:error]) {
                [self rollbackDeletionMoves:moved error:error]; return NO;
            }
        }
        if ([self commit:db error:error]) return YES;
        [self rollbackDeletionMoves:moved error:error]; return NO;
    }
}
- (BOOL)restoreTrash:(NSString*)token error:(NSError**)error{
 @synchronized(self){
 NSString*folder=[self trashPath:token];if(!folder){if(error)*error=err(@"Invalid trash path");return NO;}
 NSData*data=[NSData dataWithContentsOfFile:[folder stringByAppendingPathComponent:@"trash-entry.json"]];NSDictionary*meta=data?[NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:error]:nil;
 NSMutableDictionary*song=[meta[@"song"]mutableCopy];NSString*id=song[@"id"];
 if(!safeID(id)){if(error)*error=err(@"This older trash entry has no song metadata. Export its folder and reimport it to recover.");return NO;}
 NSMutableDictionary*db=clone([self snapshot]);for(NSDictionary*existing in db[@"songs"])if([existing[@"id"]isEqual:id]){if(error)*error=err(@"A chart with this ID already exists");return NO;}
 NSString*target=[self asset:id];NSFileManager*f=NSFileManager.defaultManager;BOOL exists=NO;
 if(!PMDeletionCheck(self.root,target,S_IFDIR,YES,&exists,error))return NO;
 if(exists){if(error)*error=err(@"Chart resource destination already exists");return NO;}
 BOOL parentExists=NO;for(NSDictionary*c in db[@"chapters"])if([c[@"id"]isEqual:song[@"targetChapter"]])parentExists=YES;
 for(NSString *key in meta[@"overrideChapters"]) {
  NSMutableDictionary *entry=db[@"chapterOverrides"][key];
  if(!entry)continue;
  NSMutableArray *added=entry[@"addedSongs"] ?: [NSMutableArray new];
  if(![added containsObject:id])[added addObject:id];
  entry[@"addedSongs"]=added;
  if([key isEqual:song[@"targetChapter"]])parentExists=YES;
 }
 if(!parentExists)song[@"targetChapter"]=@"pm_local";
 for(NSMutableDictionary*c in db[@"chapters"])if([meta[@"chapters"]containsObject:c[@"id"]]||[c[@"id"]isEqual:song[@"targetChapter"]])if(![c[@"songs"]containsObject:id])[c[@"songs"]addObject:id];
 [db[@"songs"]addObject:song];for(NSString*key in meta[@"selections"])if(!db[@"chartSelections"][key])db[@"chartSelections"][key]=id;
 if(![f moveItemAtPath:folder toPath:target error:error])return NO;
 if(![self commit:db error:error]){[self rollbackDeletionMoves:@[@{@"from":folder,@"to":target}] error:error];return NO;}
 [f removeItemAtPath:[target stringByAppendingPathComponent:@"trash-entry.json"] error:nil];return YES;
 }
}
- (BOOL)deleteTrash:(NSString*)token error:(NSError**)error{ @synchronized(self){NSString*path=[self trashPath:token];if(!path){if(error)*error=err(@"Invalid trash path");return NO;}return [NSFileManager.defaultManager removeItemAtPath:path error:error];}}
