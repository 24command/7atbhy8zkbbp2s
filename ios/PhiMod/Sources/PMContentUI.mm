#import "PMDifficultyMetadata.h"
#import "PMManagerOffset.h"
#import "PMTrashUI.h"
#import "PMOfficialUI.h"
#import "PMDiagnostics.h"
#import "PMContentUI.h"
#import "PMChapterManageUI.h"
#import "PMContentStore.h"
#import "PMContentIO.h"
#import "PMUnlockEditor.h"
#import "PMImageCropController.h"
#import "PMHookBackend.h"
#include <cmath>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <ImageIO/ImageIO.h>
// Android SongLibraryRow / OfficialTile styling; keep iOS file-picker flows.
@interface PMContentCell : UITableViewCell
@property(nonatomic,strong) PMOfficialCard *card;
@property(nonatomic,copy) NSString *coverKey;
@property(nonatomic,strong) UIImageView *cover;
@property(nonatomic,strong) UILabel *nameLabel;
@property(nonatomic,strong) UILabel *detailLabel;
@property(nonatomic,strong) UILabel *badge;
@end
@implementation PMContentCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString*)identifier{if((self=[super initWithStyle:style reuseIdentifier:identifier])){
 self.backgroundColor=UIColor.clearColor;self.selectionStyle=UITableViewCellSelectionStyleNone;self.card=[PMOfficialCard new];[self.contentView addSubview:self.card];self.cover=[UIImageView new];self.cover.contentMode=UIViewContentModeScaleAspectFill;self.cover.clipsToBounds=YES;self.cover.backgroundColor=[UIColor colorWithWhite:.25 alpha:1];self.cover.tintColor=UIColor.whiteColor;[self.card addSubview:self.cover];self.nameLabel=[UILabel new];self.nameLabel.font=[UIFont systemFontOfSize:20 weight:UIFontWeightSemibold];self.nameLabel.textColor=UIColor.whiteColor;self.nameLabel.numberOfLines=2;[self.card addSubview:self.nameLabel];self.detailLabel=[UILabel new];self.detailLabel.font=[UIFont systemFontOfSize:12];self.detailLabel.textColor=[UIColor colorWithWhite:1 alpha:.65];self.detailLabel.numberOfLines=2;[self.card addSubview:self.detailLabel];self.badge=[UILabel new];self.badge.textAlignment=NSTextAlignmentCenter;self.badge.font=[UIFont boldSystemFontOfSize:16];self.badge.textColor=UIColor.whiteColor;[self.card addSubview:self.badge];self.isAccessibilityElement=YES;}return self;}
- (void)layoutSubviews{[super layoutSubviews];self.card.frame=CGRectInset(self.contentView.bounds,10,6);CGFloat w=self.card.bounds.size.width,h=self.card.bounds.size.height,cover=MIN(170,w*.25);self.cover.frame=CGRectMake(30,8,cover,h-16);self.nameLabel.frame=CGRectMake(cover+46,12,MAX(40,w-cover-148),48);self.detailLabel.frame=CGRectMake(cover+46,62,MAX(40,w-cover-148),32);self.badge.frame=CGRectMake(w-86,30,58,44);}
- (void)prepareForReuse{[super prepareForReuse];self.coverKey=nil;self.cover.image=nil;}
- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated{[super setHighlighted:highlighted animated:animated];self.card.alpha=highlighted?.6:1;}
@end
// The coordinator may post on a different thread. Read and write both fields
// under the same lock so the prompt and bar always describe the same file.
@interface PMChartBatchProgress : NSObject
@property(nonatomic) NSUInteger fileIndex;
@property(nonatomic) double extractionFraction;
@end
@implementation PMChartBatchProgress
@end

@interface PMContentController : UITableViewController <UIDocumentPickerDelegate,UISearchResultsUpdating>
@property(nonatomic,strong) NSDictionary*db;
@property(nonatomic,strong) NSArray<NSURL*>*pendingExports;
@property(nonatomic,strong) UIDocumentPickerViewController*importPicker;
@property(nonatomic,strong) UIDocumentPickerViewController*scriptPicker;
@property(nonatomic,copy) NSString*scriptChapter;
@property(nonatomic,strong) UIDocumentPickerViewController *artPicker;
@property(nonatomic,copy) NSString *artChapter;
@property(nonatomic,copy) NSString*pendingImportMessage;
@property(nonatomic,strong) NSArray*items;
@property(nonatomic,strong) UISegmentedControl*pages;
@property(nonatomic,strong) UISearchController*search;
@property(nonatomic,strong) NSString*selectedChapter;
@property(nonatomic,strong) NSString*imageID;
@property(nonatomic,assign) BOOL imageIsChapter;
@property(nonatomic,strong) NSMutableSet<NSString*>*selectedSongIDs;
@property(nonatomic,assign) BOOL bulkSelection;
@property(nonatomic,strong) dispatch_queue_t worker;
@property(nonatomic,assign) BOOL busy;
@property(nonatomic,strong) NSCache<NSString*,UIImage*>*coverCache;
@property(nonatomic,strong) NSOperationQueue*coverWorker;
@property(nonatomic,strong) NSMutableSet<NSString*>*coverPending;
@property(nonatomic,assign) NSUInteger coverRevision;
@property(nonatomic,copy) NSString*operationTitle;
@property(nonatomic,strong) NSDate*operationStarted;
@property(nonatomic,strong) NSTimer*operationTimer;
- (void)reload;
@end
@implementation PMContentController
- (void)viewDidLoad{[super viewDidLoad];self.overrideUserInterfaceStyle=UIUserInterfaceStyleDark;self.tableView.backgroundColor=[UIColor colorWithRed:.04 green:.055 blue:.075 alpha:1];self.tableView.separatorStyle=UITableViewCellSeparatorStyleNone;self.tableView.rowHeight=124;self.tableView.contentInset=UIEdgeInsetsMake(10,0,20,0);self.title=@"PhiMod \u8c31\u5e93 / \u7ae0\u8282";self.coverCache=[NSCache new];self.coverCache.totalCostLimit=12*1024*1024;self.coverCache.countLimit=24;self.coverPending=[NSMutableSet new];self.coverRevision=NSUIntegerMax;self.coverWorker=[NSOperationQueue new];self.coverWorker.maxConcurrentOperationCount=1;self.coverWorker.qualityOfService=NSQualityOfServiceUtility;self.worker=dispatch_queue_create("phimod.content.import",dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,QOS_CLASS_USER_INITIATED,0));self.pages=[[UISegmentedControl alloc]initWithItems:@[@"\u8c31\u5e93",@"\u7ae0\u8282",@"\u539f\u7248"]];self.pages.selectedSegmentIndex=0;[self.pages addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];self.navigationItem.titleView=self.pages;self.navigationItem.leftBarButtonItems=@[[[UIBarButtonItem alloc]initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)],[[UIBarButtonItem alloc]initWithTitle:@"\u56de\u6536\u7ad9" style:UIBarButtonItemStylePlain target:self action:@selector(openTrash)]];UIBarButtonItem*add=[[UIBarButtonItem alloc]initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)];UIBarButtonItem*select=[[UIBarButtonItem alloc]initWithTitle:@"选择" style:UIBarButtonItemStylePlain target:self action:@selector(toggleBulkSelection)];self.navigationItem.rightBarButtonItems=@[select,add];self.selectedSongIDs=[NSMutableSet new];self.search=[[UISearchController alloc]initWithSearchResultsController:nil];self.search.obscuresBackgroundDuringPresentation=NO;self.search.searchResultsUpdater=self;self.navigationItem.searchController=self.search;self.definesPresentationContext=YES;self.toolbarItems=@[[[UIBarButtonItem alloc]initWithTitle:@"导入 ZIP / PEZ" style:UIBarButtonItemStylePlain target:self action:@selector(importFiles)],[[UIBarButtonItem alloc]initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil],[[UIBarButtonItem alloc]initWithTitle:@"应用到游戏" style:UIBarButtonItemStylePlain target:self action:@selector(apply)]];self.navigationController.toolbarHidden=NO;[self reload];}
- (void)dealloc{[self.operationTimer invalidate];[self.coverWorker cancelAllOperations];}
- (void)didReceiveMemoryWarning{[super didReceiveMemoryWarning];[self.coverCache removeAllObjects];}
- (void)loadCover:(NSString*)folder cell:(PMContentCell*)cell{
 if(!folder.length){cell.coverKey=nil;return;}
 NSString*path=[folder stringByAppendingPathComponent:@"image.png"],*key=[NSString stringWithFormat:@"%lu:%@",(unsigned long)self.coverRevision,path];cell.coverKey=key;
 UIImage*cached=[self.coverCache objectForKey:key];if(cached){cell.cover.image=cached;cell.cover.contentMode=UIViewContentModeScaleAspectFill;return;}
 if([self.coverPending containsObject:key])return;[self.coverPending addObject:key];NSUInteger revision=self.coverRevision;__weak PMContentController*weakSelf=self;
 [self.coverWorker addOperationWithBlock:^{@autoreleasepool{
  CGImageSourceRef source=CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],(__bridge CFDictionaryRef)@{(NSString*)kCGImageSourceShouldCache:@NO});
  CGImageRef bitmap=source?CGImageSourceCreateThumbnailAtIndex(source,0,(__bridge CFDictionaryRef)@{(NSString*)kCGImageSourceCreateThumbnailFromImageAlways:@YES,(NSString*)kCGImageSourceCreateThumbnailWithTransform:@YES,(NSString*)kCGImageSourceShouldCacheImmediately:@YES,(NSString*)kCGImageSourceThumbnailMaxPixelSize:@384}):nullptr;
  UIImage*image=bitmap?[UIImage imageWithCGImage:bitmap]:nil;NSUInteger cost=bitmap?CGImageGetBytesPerRow(bitmap)*CGImageGetHeight(bitmap):0;if(bitmap)CGImageRelease(bitmap);if(source)CFRelease(source);
  dispatch_async(dispatch_get_main_queue(),^{PMContentController*owner=weakSelf;if(!owner)return;[owner.coverPending removeObject:key];if(owner.coverRevision!=revision||!image)return;[owner.coverCache setObject:image forKey:key cost:cost];for(PMContentCell*visible in owner.tableView.visibleCells)if([visible.coverKey isEqualToString:key]){visible.cover.image=image;visible.cover.contentMode=UIViewContentModeScaleAspectFill;}});
 }}];
}
- (void)setOperation:(NSString*)title{
 self.operationTitle=title;self.operationStarted=NSDate.date;self.navigationItem.prompt=title;
 [self.operationTimer invalidate];__weak PMContentController*weakSelf=self;
 self.operationTimer=[NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer*timer){PMContentController*owner=weakSelf;if(!owner||!owner.busy){[timer invalidate];return;}NSInteger elapsed=(NSInteger)-owner.operationStarted.timeIntervalSinceNow;owner.navigationItem.prompt=[NSString stringWithFormat:@"%@ · %ld 秒",owner.operationTitle?:@"正在处理文件",(long)elapsed];}];
}
- (UIViewController *)managementPresenter {
    UISearchController *search = self.search;
    if (search.presentingViewController && !search.isBeingDismissed) {
        [search.searchBar resignFirstResponder];
        return search;
    }
    return self;
}
- (void)message:(NSString*)text {UIAlertController*a=[UIAlertController alertControllerWithTitle:@"PhiMod" message:text preferredStyle:UIAlertControllerStyleAlert];[a addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];[[self managementPresenter] presentViewController:a animated:YES completion:nil];}
- (void)openTrash{if(!self.busy)PMShowTrash(self, ^{ [self reload]; });}
- (void)close {if(self.busy){[self message:@"正在处理文件，请等待任务完成"];return;}[self dismissViewControllerAnimated:YES completion:nil];}
- (void)reload {NSUInteger revision=PMContentStore.shared.revision;if(self.coverRevision!=revision){self.coverRevision=revision;[self.coverCache removeAllObjects];[self.coverWorker cancelAllOperations];[self.coverPending removeAllObjects];}if(!self.busy){[self.operationTimer invalidate];self.operationTimer=nil;self.operationTitle=nil;}if(self.pages.selectedSegmentIndex!=0&&self.bulkSelection){self.bulkSelection=NO;[self.selectedSongIDs removeAllObjects];}self.db=[PMContentStore.shared snapshot];NSArray*all=self.pages.selectedSegmentIndex==1?self.db[@"chapters"]:self.pages.selectedSegmentIndex==2?[PMHookBackend contentSnapshot][@"chapters"]:self.db[@"songs"];NSMutableArray*filtered=[NSMutableArray new];NSString*q=self.search.searchBar.text.lowercaseString ?: @"";for(NSDictionary*x in all){NSString*hay=[NSString stringWithFormat:@"%@ %@ %@ %@",x[@"title"] ?: x[@"songInfo"][@"title"] ?: x[@"name"],x[@"composer"] ?: @"",x[@"id"] ?: x[@"chapterCode"],x[@"level"] ?: @""];if(!q.length||[hay.lowercaseString containsString:q])[filtered addObject:x];}self.items=filtered;UIBarButtonItem*select=[[UIBarButtonItem alloc]initWithTitle:self.bulkSelection?@"完成选择":@"选择" style:UIBarButtonItemStylePlain target:self action:@selector(toggleBulkSelection)];UIBarButtonItem*add=self.navigationItem.rightBarButtonItems.lastObject ?: [[UIBarButtonItem alloc]initWithBarButtonSystemItem:UIBarButtonSystemItemAdd target:self action:@selector(add)];select.enabled=self.pages.selectedSegmentIndex==0&&!self.busy;self.navigationItem.rightBarButtonItems=@[select,add];self.navigationItem.prompt=self.busy?(self.operationTitle?:@"正在处理文件…"):self.bulkSelection?@"选择多首谱面，再批量导出或删除":@"Changes are saved locally; Apply to Game returns to Chapter Selector";[self updateToolbar];[self.tableView reloadData];}
- (void)updateSearchResultsForSearchController:(UISearchController*)s{[self reload];}
- (NSInteger)tableView:(UITableView*)table numberOfRowsInSection:(NSInteger)section{return self.items.count;}
- (UITableViewCell*)tableView:(UITableView*)table cellForRowAtIndexPath:(NSIndexPath*)index{
 PMContentCell*c=(PMContentCell*)[table dequeueReusableCellWithIdentifier:@"officialItem"];if(!c)c=[[PMContentCell alloc]initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"officialItem"];NSDictionary*x=self.items[index.row];BOOL chapter=self.pages.selectedSegmentIndex!=0;c.nameLabel.text=chapter?(x[@"name"] ?: x[@"songInfo"][@"title"]):x[@"title"];c.detailLabel.text=chapter?[NSString stringWithFormat:@"%@ · %lu 首",x[@"id"] ?: x[@"chapterCode"],(unsigned long)[(x[@"songs"] ?: x[@"songInfo"][@"songs"])count]]:[NSString stringWithFormat:@"%@ %@ · %@ · %@",x[@"level"],PMDifficultyText(x),x[@"sourceFormat"] ?: @"JSON",x[@"composer"] ?: @""];NSString*folder=[PMContentStore.shared coverFolder:x[@"id"]?:x[@"chapterCode"]];c.cover.image=[UIImage systemImageNamed:chapter?@"rectangle.stack":@"music.note"];c.cover.contentMode=UIViewContentModeCenter;[self loadCover:folder cell:c];c.badge.text=chapter?@"›":x[@"level"];NSDictionary*colors=@{@"EZ":[UIColor colorWithRed:0 green:.7 blue:.25 alpha:1],@"HD":[UIColor colorWithRed:0 green:.5 blue:1 alpha:1],@"IN":[UIColor colorWithRed:.8 green:.1 blue:.3 alpha:1],@"AT":[UIColor colorWithWhite:.25 alpha:1]};c.badge.backgroundColor=chapter?UIColor.clearColor:(colors[x[@"level"] ?: @""] ?: UIColor.darkGrayColor);NSArray*rgb=PMDifficultyRGB(x[@"difficultyRGB"]?:@"");if(!chapter&&rgb.count==3)c.badge.backgroundColor=[UIColor colorWithRed:[rgb[0]doubleValue]/255. green:[rgb[1]doubleValue]/255. blue:[rgb[2]doubleValue]/255. alpha:1];c.accessoryType=self.bulkSelection&&[self.selectedSongIDs containsObject:x[@"id"]]?UITableViewCellAccessoryCheckmark:UITableViewCellAccessoryNone;c.accessibilityLabel=[NSString stringWithFormat:@"%@，%@",c.nameLabel.text,c.detailLabel.text];c.accessibilityHint=@"打开谱面或章节操作";return c;
}
- (void)toggleBulkSelection{if(self.busy||self.pages.selectedSegmentIndex!=0)return;self.bulkSelection=!self.bulkSelection;if(!self.bulkSelection)[self.selectedSongIDs removeAllObjects];[self reload];}
- (void)updateToolbar {
    if (!self.bulkSelection) {
        self.toolbarItems = @[
            [[UIBarButtonItem alloc] initWithTitle:@"导入 ZIP / PEZ" style:UIBarButtonItemStylePlain target:self action:@selector(importFiles)],
            [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil],
            [[UIBarButtonItem alloc] initWithTitle:@"\u5e94\u7528\u5230\u6e38\u620f" style:UIBarButtonItemStylePlain target:self action:@selector(apply)]
        ];
        return;
    }
    NSString *selectTitle = self.selectedSongIDs.count == self.items.count ? @"\u53d6\u6d88\u5168\u9009" : @"\u5168\u9009";
    UIBarButtonItem *all = [[UIBarButtonItem alloc] initWithTitle:selectTitle style:UIBarButtonItemStylePlain target:self action:@selector(toggleSelectAll)];
    UIBarButtonItem *exportButton = [[UIBarButtonItem alloc] initWithTitle:[NSString stringWithFormat:@"\u5bfc\u51fa (%lu)", (unsigned long)self.selectedSongIDs.count] style:UIBarButtonItemStylePlain target:self action:@selector(exportSelected)];
    exportButton.enabled = self.selectedSongIDs.count > 0 && !self.busy;
    UIBarButtonItem *remove = [[UIBarButtonItem alloc] initWithTitle:[NSString stringWithFormat:@"\u5220\u9664 (%lu)", (unsigned long)self.selectedSongIDs.count] style:UIBarButtonItemStyleDone target:self action:@selector(removeSelected)];
    remove.tintColor = UIColor.systemRedColor;
    remove.enabled = self.selectedSongIDs.count > 0 && !self.busy;
    UIBarButtonItem*move=[[UIBarButtonItem alloc]initWithTitle:@"\u79fb\u52a8\u5230\u7ae0\u8282" style:UIBarButtonItemStylePlain target:self action:@selector(moveSelected)];move.enabled=self.selectedSongIDs.count>0&&!self.busy;
    self.toolbarItems = @[all,move,
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil],
        exportButton,
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil],
        remove];
}
- (void)moveSelected{if(self.busy||!self.selectedSongIDs.count)return;NSArray*ids=self.selectedSongIDs.allObjects;PMChooseChapter([self managementPresenter],^(NSString*chapter){NSError*error=nil;if(![PMContentStore.shared assignSongs:ids toChapter:chapter move:YES error:&error])[self message:error.localizedDescription];else{[self.selectedSongIDs removeAllObjects];[self reload];}});}
- (void)toggleSelectAll{if(self.selectedSongIDs.count==self.items.count)[self.selectedSongIDs removeAllObjects];else{[self.selectedSongIDs removeAllObjects];for(NSDictionary*song in self.items)if([song[@"id"] isKindOfClass:NSString.class])[self.selectedSongIDs addObject:song[@"id"]];}[self.tableView reloadData];[self updateToolbar];}
- (void)removeSelected{if(self.busy||!self.selectedSongIDs.count)return;NSArray*ids=self.selectedSongIDs.allObjects;UIAlertController*confirm=[UIAlertController alertControllerWithTitle:@"批量删除谱面" message:[NSString stringWithFormat:@"将删除 %lu 首谱面，并把资源移入回收目录。",(unsigned long)ids.count] preferredStyle:UIAlertControllerStyleAlert];[confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];[confirm addAction:[UIAlertAction actionWithTitle:@"Delete" style:UIAlertActionStyleDestructive handler:^(UIAlertAction*a){self.busy=YES;[self reload];dispatch_async(self.worker,^{NSError*error=nil;BOOL ok=[PMContentStore.shared removeSongs:ids error:&error];dispatch_async(dispatch_get_main_queue(),^{self.busy=NO;if(ok)[self.selectedSongIDs removeAllObjects];[self reload];if(!ok)[self message:error.localizedDescription ?: @"批量删除失败"];});});}]];[self presentViewController:confirm animated:YES completion:nil];}
- (void)exportSelected{if(self.busy||!self.selectedSongIDs.count)return;NSArray*ids=self.selectedSongIDs.allObjects;self.busy=YES;[self setOperation:@"正在批量导出"];[self reload];dispatch_async(self.worker,^{NSMutableArray<NSURL*>*urls=[NSMutableArray new];NSError*error=nil;for(NSString*songID in ids){NSURL*url=nil;@autoreleasepool{url=[PMContentStore.shared exportSong:songID error:&error];}if(!url)break;[urls addObject:url];}dispatch_async(dispatch_get_main_queue(),^{self.busy=NO;[self reload];if(error||urls.count!=ids.count){[PMContentStore.shared cleanupExports:urls];[self message:error.localizedDescription ?: @"批量导出失败"];return;}UIActivityViewController*share=[[UIActivityViewController alloc]initWithActivityItems:urls applicationActivities:nil];share.completionWithItemsHandler=^(UIActivityType type,BOOL completed,NSArray*items,NSError*error){[PMContentStore.shared cleanupExports:urls];};share.popoverPresentationController.barButtonItem=self.toolbarItems.count>2?self.toolbarItems[2]:nil;[self presentViewController:share animated:YES completion:nil];});});}
- (void)sheet:(UIAlertController*)a row:(NSIndexPath*)index{a.popoverPresentationController.sourceView=self.tableView;a.popoverPresentationController.sourceRect=[self.tableView rectForRowAtIndexPath:index];[a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];[[self managementPresenter] presentViewController:a animated:YES completion:nil];}
- (BOOL)save:(NSDictionary*)db{NSError*e=nil;BOOL ok=[PMContentStore.shared commit:db error:&e];if(!ok)[self message:e.localizedDescription];[self reload];return ok;}
- (void)tableView:(UITableView*)table didSelectRowAtIndexPath:(NSIndexPath*)index{[table deselectRowAtIndexPath:index animated:YES];if(self.busy)return;NSDictionary*x=self.items[index.row];if(self.bulkSelection&&self.pages.selectedSegmentIndex==0){NSString*songID=x[@"id"];if([self.selectedSongIDs containsObject:songID])[self.selectedSongIDs removeObject:songID];else[self.selectedSongIDs addObject:songID];[self.tableView reloadRowsAtIndexPaths:@[index] withRowAnimation:UITableViewRowAnimationNone];[self updateToolbar];return;}NSString*id=x[@"id"] ?: x[@"chapterCode"];BOOL chapter=self.pages.selectedSegmentIndex!=0;UIAlertController*a=[UIAlertController alertControllerWithTitle:chapter?(x[@"name"] ?: x[@"songInfo"][@"title"]):x[@"title"] message:nil preferredStyle:UIAlertControllerStyleActionSheet];
 [a addAction:[UIAlertAction actionWithTitle:chapter?@"打开原版选曲":@"播放此谱面" style:UIAlertActionStyleDefault handler:^(UIAlertAction*action){NSDictionary*r=[PMHookBackend contentCommand:chapter?@"chapter":@"play" identifier:id slot:[@[@"EZ",@"HD",@"IN",@"AT"]indexOfObject:x[@"level"]]];if([r[@"ok"] boolValue])[self dismissViewControllerAnimated:YES completion:nil];else[self message:r[@"message"]];}]];
 [a addAction:[UIAlertAction actionWithTitle:@"编辑信息" style:UIAlertActionStyleDefault handler:^(UIAlertAction*action){[self edit:x chapter:chapter];}]];
 if(self.pages.selectedSegmentIndex!=2)[a addAction:[UIAlertAction actionWithTitle:@"\u89e3\u9501\u6761\u4ef6" style:UIAlertActionStyleDefault handler:^(UIAlertAction*action){PMShowUnlockEditor(self,id);}]];
 {[a addAction:[UIAlertAction actionWithTitle:@"更换封面（系统文件选择）" style:UIAlertActionStyleDefault handler:^(UIAlertAction*action){self.imageID=id;self.imageIsChapter=chapter;UIDocumentPickerViewController*p=[[UIDocumentPickerViewController alloc]initForOpeningContentTypes:@[UTTypeImage] asCopy:YES];p.delegate=self;[self presentViewController:p animated:YES completion:nil];}]];if(self.pages.selectedSegmentIndex!=2)[a addAction:[UIAlertAction actionWithTitle:chapter?@"导出章节包":@"导出谱包" style:UIAlertActionStyleDefault handler:^(UIAlertAction*action){[self export:id chapter:chapter];}]];}
 if(chapter&&self.pages.selectedSegmentIndex!=2){
  BOOL exists=[PMContentStore.shared hasChapterScript:id];
  [a addAction:[UIAlertAction actionWithTitle:exists?@"替换 OS 脚本…":@"导入 OS 脚本…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
   UTType *type=[UTType typeWithFilenameExtension:@"lua"];UIDocumentPickerViewController *picker=[[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[type?:UTTypeData] asCopy:YES];
   self.scriptPicker=picker;self.scriptChapter=id;picker.delegate=self;[self presentViewController:picker animated:YES completion:nil];
  }]];
  [a addAction:[UIAlertAction actionWithTitle:@"导入 OS 素材…" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
   UIDocumentPickerViewController *p=[[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypePNG,UTTypeJPEG,UTTypeGIF,UTTypeMPEG4Movie,[UTType typeWithFilenameExtension:@"mov"]?:UTTypeMovie,[UTType typeWithFilenameExtension:@"webp"]?:UTTypeImage] asCopy:YES];p.allowsMultipleSelection=YES;p.delegate=self;self.artPicker=p;self.artChapter=id;[self presentViewController:p animated:YES completion:nil];
  }]];
  if(exists)[a addAction:[UIAlertAction actionWithTitle:@"移除 OS 脚本" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
   UIAlertController *ask=[UIAlertController alertControllerWithTitle:@"移除此章节的 OS 脚本？" message:@"不会删除章节资源或曲目。" preferredStyle:UIAlertControllerStyleAlert];
   [ask addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
   [ask addAction:[UIAlertAction actionWithTitle:@"移除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *confirm){NSError *e=nil;if(![PMContentStore.shared setChapterScript:nil chapter:id error:&e])[self message:e.localizedDescription];else [self reload];}]];[self presentViewController:ask animated:YES completion:nil];
  }]];
 }
 if(chapter)[a addAction:[UIAlertAction actionWithTitle:@"\u7ba1\u7406\u7ae0\u8282\u66f2\u76ee / \u6dfb\u52a0\u5b98\u8c31" style:UIAlertActionStyleDefault handler:^(UIAlertAction*x){PMShowChapterSongs(self,id);}]];
 if(!chapter){[a addAction:[UIAlertAction actionWithTitle:@"移动到章节" style:UIAlertActionStyleDefault handler:^(UIAlertAction*action){[self move:id index:index];}]];[a addAction:[UIAlertAction actionWithTitle:@"分组 / 多难度合并" style:UIAlertActionStyleDefault handler:^(UIAlertAction*action){[self group:x];}]];[a addAction:[UIAlertAction actionWithTitle:@"删除谱面（资源移入回收目录）" style:UIAlertActionStyleDestructive handler:^(UIAlertAction*action){NSError*e=nil;if(![PMContentStore.shared removeSong:id error:&e])[self message:e.localizedDescription];[self reload];}]];}else if(self.pages.selectedSegmentIndex==2){[a addAction:[UIAlertAction actionWithTitle:[self.db[@"hiddenChapters"] containsObject:id]?@"恢复章节显示":@"隐藏章节（可在本页恢复）" style:UIAlertActionStyleDefault handler:^(UIAlertAction*action){NSMutableDictionary*d=[[PMContentStore.shared snapshot] mutableCopy];NSMutableArray*h=[d[@"hiddenChapters"] mutableCopy];if([h containsObject:id])[h removeObject:id];else[h addObject:id];d[@"hiddenChapters"]=h;[self save:d];}]];}else{[a addAction:[UIAlertAction actionWithTitle:@"导入谱包到此章节" style:UIAlertActionStyleDefault handler:^(UIAlertAction*action){self.selectedChapter=id;[self importFiles];}]];[a addAction:[UIAlertAction actionWithTitle:@"排列章节（指定前一位置）" style:UIAlertActionStyleDefault handler:^(UIAlertAction*action){[self orderChapter:id];}]];
  if(id.length && ![id isEqualToString:@"pm_local"]){
   NSString *title = x[@"name"] ?: x[@"title"] ?: id;
   [a addAction:[UIAlertAction actionWithTitle:@"删除章节（谱面保留）" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
    [self confirmRemovalOfChapter:id title:title trashOwnedSongs:NO];
   }]];
   [a addAction:[UIAlertAction actionWithTitle:@"删除章节并回收所属谱面" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
    [self confirmRemovalOfChapter:id title:title trashOwnedSongs:YES];
   }]];
  }
 }
 [self sheet:a row:index];}
- (void)edit:(NSDictionary*)item chapter:(BOOL)chapter{BOOL official=self.pages.selectedSegmentIndex==2;NSArray*keys=chapter?@[@"name",@"subtitle",@"banner"]:@[@"title",@"composer",@"charter",@"illustrator",@"level",@"difficulty",@"offsetMs",@"preview",@"previewEnd",@"difficultyRGB"];NSArray*titles=chapter?@[@"章节名称",@"副标题",@"横幅"]:@[@"曲名",@"曲师",@"谱师",@"画师",@"难度名称（也可自定义）",@"难度显示（数字或文字）",@"谱面校正 / ms（正值推迟）",@"预览起点 / 秒",@"预览终点 / 秒",@"选框 RGB：255,128,0（留空用 AT）"];UIAlertController*a=[UIAlertController alertControllerWithTitle:@"编辑信息" message:@"保存后点击应用到游戏" preferredStyle:UIAlertControllerStyleAlert];for(NSUInteger i=0;i<keys.count;++i){[a addTextFieldWithConfigurationHandler:^(UITextField*f){f.placeholder=titles[i];id value=item[keys[i]];if([keys[i] isEqual:@"offsetMs"]&&!value)value=@0;if(!chapter&&i==5)value=PMDifficultyText(item);if(official){NSString*key=[@{@"name":@"title",@"subtitle":@"subTitle",@"banner":@"banner"} objectForKey:keys[i]];value=item[@"songInfo"][key];}f.text=[value description] ?: @"";if(i>=6)f.keyboardType=UIKeyboardTypeNumbersAndPunctuation;}];}[a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];[a addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction*action){NSMutableDictionary*d=[[PMContentStore.shared snapshot]mutableCopy],*edited=[item mutableCopy];for(NSUInteger i=0;i<keys.count;++i){NSString*v=a.textFields[i].text ?: @"";if([keys[i] isEqual:@"offsetMs"]){
 NSNumber *ms=PMManagerOffsetMs(v);
 if(!ms){[self message:@"谱面校正须为有效毫秒数，输入 0 可取消校正"];return;}
 edited[keys[i]]=ms;
}else if(!chapter&&i>=7&&i<=8){NSScanner*scanner=[NSScanner scannerWithString:v];double value=0;if(![scanner scanDouble:&value]||!scanner.isAtEnd||!std::isfinite(value)){[self message:@"数值格式无效"];return;}edited[keys[i]]=@(value);}else edited[keys[i]]=v;}if(!chapter){NSString*name=PMDifficultyName(edited[@"level"]);if(name.length>32||[name rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location!=NSNotFound){[self message:@"难度名称最多32字，不能包含控制字符"];return;}int stock=PMStockDifficulty(name);edited[@"level"]=stock<0?name:name.uppercaseString;edited[@"difficultyText"]=[edited[@"difficulty"]description]?:@"";edited[@"difficulty"]=@(PMDifficultyNumber(edited[@"difficultyText"]));if(!PMDifficultyRGB(edited[@"difficultyRGB"]?:@"")){[self message:@"RGB 请填写三个 0–255 整数，以英文逗号分隔"];return;}}if(official){NSMutableDictionary*overrides=[d[@"chapterOverrides"]mutableCopy] ?: [NSMutableDictionary new];NSMutableDictionary*patch=[overrides[item[@"chapterCode"]]mutableCopy]?:[NSMutableDictionary new];patch[@"title"]=edited[@"name"];patch[@"subTitle"]=edited[@"subtitle"];patch[@"banner"]=edited[@"banner"];overrides[item[@"chapterCode"]]=patch;d[@"chapterOverrides"]=overrides;}else{NSMutableArray*list=[d[chapter?@"chapters":@"songs"]mutableCopy];for(NSUInteger i=0;i<list.count;++i)if([list[i][@"id"] isEqualToString:item[@"id"]])list[i]=edited;d[chapter?@"chapters":@"songs"]=list;}[self save:d];}]];[self presentViewController:a animated:YES completion:nil];}
- (void)add {if(self.busy)return;if(self.pages.selectedSegmentIndex==0){[self importFiles];return;}UIAlertController*a=[UIAlertController alertControllerWithTitle:@"新建章节" message:nil preferredStyle:UIAlertControllerStyleAlert];[a addTextFieldWithConfigurationHandler:^(UITextField*f){f.placeholder=@"章节名称";}];[a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];[a addAction:[UIAlertAction actionWithTitle:@"创建" style:UIAlertActionStyleDefault handler:^(UIAlertAction*x){NSString*name=a.textFields.firstObject.text;if(!name.length)return;NSMutableDictionary*d=[[PMContentStore.shared snapshot]mutableCopy];NSMutableArray*c=[d[@"chapters"]mutableCopy];NSString*id=[@"pm_" stringByAppendingString:[NSUUID.UUID.UUIDString stringByReplacingOccurrencesOfString:@"-" withString:@""]];[c addObject:@{@"id":id,@"name":name,@"subtitle":@"LOCAL CHARTS",@"songs":@[]}];d[@"chapters"]=c;[self save:d];}]];[self presentViewController:a animated:YES completion:nil];}
- (void)move:(NSString*)identifier index:(NSIndexPath*)index{PMChooseChapter([self managementPresenter],^(NSString*chapter){NSError*error=nil;if(![PMContentStore.shared assignSongs:@[identifier] toChapter:chapter move:YES error:&error])[self message:error.localizedDescription];[self reload];});}

- (void)group:(NSDictionary*)song{UIAlertController*a=[UIAlertController alertControllerWithTitle:@"多难度分组" message:@"填写另一谱面的 ID 合并为同一首；留空恢复独立。原版同难度以最后选择为准；额外难度追加到目标歌曲后。" preferredStyle:UIAlertControllerStyleAlert];[a addTextFieldWithConfigurationHandler:^(UITextField*f){f.text=song[@"groupId"];f.placeholder=@"pm_... 或原版歌曲 ID";}];[a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];[a addAction:[UIAlertAction actionWithTitle:@"保存并选用此版本" style:UIAlertActionStyleDefault handler:^(UIAlertAction*x){NSString*group=a.textFields.firstObject.text.length?a.textFields.firstObject.text:song[@"id"];NSMutableDictionary*d=[[PMContentStore.shared snapshot]mutableCopy];for(NSDictionary*target in d[@"songs"])if([target[@"id"]isEqualToString:group]){group=[target[@"groupId"]length]?target[@"groupId"]:group;break;}for(NSMutableDictionary*s in d[@"songs"])if([s[@"id"] isEqualToString:song[@"id"]])s[@"groupId"]=group;NSMutableDictionary*choices=[d[@"chartSelections"]mutableCopy] ?: [NSMutableDictionary new];int slot=PMStockDifficulty(song[@"level"]);if(slot>=0)choices[[NSString stringWithFormat:@"%@@%d",group,slot]]=song[@"id"];else{NSInteger order=0;for(NSDictionary*v in d[@"songs"])if([v[@"groupId"]isEqualToString:group])order=MAX(order,[v[@"difficultyOrder"]integerValue]+1);for(NSMutableDictionary*v in d[@"songs"])if([v[@"id"]isEqualToString:song[@"id"]])v[@"difficultyOrder"]=@(order);}d[@"chartSelections"]=choices;[self save:d];}]];[self presentViewController:a animated:YES completion:nil];}
- (void)confirmRemovalOfChapter:(NSString *)identifier title:(NSString *)title trashOwnedSongs:(BOOL)trashOwnedSongs {
 if (self.busy) return;
 NSString *detail = trashOwnedSongs ? @"本章所属的自定义谱面将移入回收站。仅引用的谱面和原版曲目会保留。" : @"本章所属的自定义谱面将保留在默认收藏章节。";
 NSString *message = [NSString stringWithFormat:@"%@\n章节资源和章节进度将被删除。", detail];
 UIAlertController *ask = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"删除「%@」？", title]
     message:message preferredStyle:UIAlertControllerStyleAlert];
 [ask addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
 [ask addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
  self.busy = YES;
  [self setOperation:@"正在删除章节"];
  [self reload];
  dispatch_async(self.worker, ^{
   NSError *error = nil;
   BOOL ok = [PMContentStore.shared removeChapter:identifier trashOwnedSongs:trashOwnedSongs error:&error];
   dispatch_async(dispatch_get_main_queue(), ^{
    self.busy = NO;
    if (ok && [self.selectedChapter isEqualToString:identifier]) self.selectedChapter = nil;
    [self reload];
    if (!ok) [self message:error.localizedDescription ?: @"章节删除失败"];
   });
  });
 }]];
 [self presentViewController:ask animated:YES completion:nil];
}
- (void)orderChapter:(NSString*)identifier{UIAlertController*a=[UIAlertController alertControllerWithTitle:@"排列到此章节之前" message:nil preferredStyle:UIAlertControllerStyleActionSheet];NSMutableArray*chapters=[self.db[@"chapters"]mutableCopy];[chapters addObjectsFromArray:[PMHookBackend contentSnapshot][@"chapters"] ?: @[]];for(NSDictionary*c in chapters){NSString*id=c[@"id"] ?: c[@"chapterCode"];if([id isEqualToString:identifier])continue;[a addAction:[UIAlertAction actionWithTitle:c[@"name"] ?: c[@"songInfo"][@"title"] style:UIAlertActionStyleDefault handler:^(UIAlertAction*x){NSMutableDictionary*d=[[PMContentStore.shared snapshot]mutableCopy];for(NSMutableDictionary*v in d[@"chapters"])if([v[@"id"]isEqualToString:identifier])v[@"before"]=id;[self save:d];}]];}a.popoverPresentationController.barButtonItem=self.navigationItem.rightBarButtonItem;[a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];[self presentViewController:a animated:YES completion:nil];}
// Results may arrive before UIKit finishes its own picker dismissal. Keep them
// until the manager is visible; import execution never depends on this callback.
- (void)showPendingImportMessage {
 if(!self.pendingImportMessage||!self.isViewLoaded||!self.view.window||self.presentedViewController||self.isBeingDismissed||self.navigationController.isBeingDismissed)return;
 if(self.transitionCoordinator||self.navigationController.transitionCoordinator){
  __weak PMContentController*weakSelf=self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.1*NSEC_PER_SEC)),dispatch_get_main_queue(),^{[weakSelf showPendingImportMessage];});
  return;
 }
 NSString*message=self.pendingImportMessage;self.pendingImportMessage=nil;[self message:message];
}
- (void)viewDidAppear:(BOOL)animated {
 [super viewDidAppear:animated];[self showPendingImportMessage];
}
- (void)importFiles {
 if(self.busy||self.importPicker)return;self.imageID=nil;self.imageIsChapter=NO;
 PMDiagnosticsWrite("Content picker presenting (copy import)");
 // Imported copies remain readable after the picker closes. Opening in place
 // requires provider access and can block while Files is still presenting.
 UIDocumentPickerViewController*p=[[UIDocumentPickerViewController alloc]initForOpeningContentTypes:@[UTTypeData,UTTypeZIP] asCopy:YES];
 self.importPicker=p;p.allowsMultipleSelection=YES;p.delegate=self;[self presentViewController:p animated:YES completion:nil];
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController*)picker {
 if(picker==self.artPicker){self.artPicker=nil;self.artChapter=nil;}
 if(picker==self.scriptPicker){self.scriptPicker=nil;self.scriptChapter=nil;}
 if(self.pendingExports){[PMContentStore.shared cleanupExports:self.pendingExports];self.pendingExports=nil;}
 if(picker==self.importPicker){self.importPicker=nil;picker.delegate=nil;}
 PMDiagnosticsWrite("Content picker cancelled");self.imageID=nil;self.imageIsChapter=NO;
 [picker dismissViewControllerAnimated:YES completion:nil];
}
- (void)showImportProgress:(PMChartBatchProgress*)state files:(NSArray<NSURL*>*)files {
 UIProgressView *bar=[[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
 bar.frame=CGRectMake(0,0,160,4);
 bar.accessibilityLabel=@"导入总进度";
 self.navigationItem.titleView=bar;
 NSDate *started=NSDate.date;
 __weak PMContentController *weakSelf=self;
 [self.operationTimer invalidate];
 self.operationTimer=[NSTimer timerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer){
  PMContentController *owner=weakSelf;
  if(!owner){[timer invalidate];return;}
  NSUInteger index;
  double fraction;
  @synchronized(state){index=state.fileIndex;fraction=state.extractionFraction;}
  // Files have equal weight. Reserve the final tenth for store processing.
  bar.progress=(index+0.9*fraction)/files.count;
  NSString *phase=fraction==1 ? @"正在处理" : @"正在解压";
  NSString *title=[NSString stringWithFormat:@"%@ %lu / %lu：%@ · %ld 秒",phase,
                   (unsigned long)(index+1),(unsigned long)files.count,files[index].lastPathComponent,
                   (long)(-started.timeIntervalSinceNow)];
  if(![title isEqualToString:owner.operationTitle]){
   owner.operationTitle=title;
   owner.navigationItem.prompt=title;
  }
 }];
 [[NSRunLoop mainRunLoop] addTimer:self.operationTimer forMode:NSRunLoopCommonModes];
 [self.operationTimer fire];
}
- (void)importSelectedURLs:(NSArray<NSURL*>*)urls picker:(UIDocumentPickerViewController*)picker {
 // Consume the selection on the main thread before scheduling any work. A late
 // or repeated delegate call cannot enqueue this picker a second time.
 self.importPicker=nil;picker.delegate=nil;
 NSArray<NSURL*>*selected=[urls copy];NSString*chapter=[self.selectedChapter copy];
 PMChartBatchProgress *state=[PMChartBatchProgress new];
 if(selected.count){self.busy=YES;[self showImportProgress:state files:selected];}
 else self.pendingImportMessage=@"未收到可导入的文件，请重新选择";
 if(picker.presentingViewController&&!picker.isBeingDismissed)
  [picker dismissViewControllerAnimated:YES completion:^{[self showPendingImportMessage];}];
 [self showPendingImportMessage];
 if(!selected.count)return;
 PMDiagnosticsWrite([NSString stringWithFormat:@"Content picker selected %lu files",(unsigned long)selected.count].UTF8String);
 // Exactly one enqueue, independent of UIKit's automatic dismissal/completion.
 // importURL owns per-file security access and coordinated provider reads, and
 // releases access/staging in its finally block. Never acquire a batch on main.
 dispatch_async(self.worker,^{
  NSMutableArray<NSString*>*errors=[NSMutableArray new];NSUInteger done=0,index=0,failed=0;
  for(NSURL*url in selected){@autoreleasepool{
   @synchronized(state){state.fileIndex=index++;state.extractionFraction=0;}
   NSError*e=nil;BOOL ok=NO;NSTimeInterval began=NSDate.timeIntervalSinceReferenceDate;
   PMDiagnosticsWrite([NSString stringWithFormat:@"Content import begin: %@",url.lastPathComponent].UTF8String);
   NSNotificationCenter *center=NSNotificationCenter.defaultCenter;
   id observer=[center addObserverForName:@"PMChartImportBytes" object:url queue:nil usingBlock:^(NSNotification *note){
    uint64_t written=[note.userInfo[@"done"] unsignedLongLongValue];
    uint64_t total=[note.userInfo[@"total"] unsignedLongLongValue];
    double fraction=written==total ? 1.0 : (total ? (double)written/total : 0.0);
    @synchronized(state){state.extractionFraction=MAX(state.extractionFraction,MIN(1.0,fraction));}
   }];
   @try{ok=[PMContentStore.shared importURL:url chapter:chapter error:&e];}
   @catch(NSException*exception){e=[NSError errorWithDomain:@"PhiMod.Import" code:1 userInfo:@{NSLocalizedDescriptionKey:exception.reason ?: exception.name}];}
   @finally{[center removeObserver:observer];}
   if(ok)done++;else{
    ++failed;
    // Bound retained error text even when a large batch or provider fails.
    if(errors.count<20){
     NSString*detail=[NSString stringWithFormat:@"%@：%@ (%@ %ld)",url.lastPathComponent,e.localizedDescription?:@"失败",e.domain?:@"Import",(long)e.code];
     [errors addObject:detail.length>512?[[detail substringToIndex:512]stringByAppendingString:@"…"]:detail];
    }
   }
   PMDiagnosticsWrite([NSString stringWithFormat:@"Content import %@: %@ %.2fs %@ (%@ %ld)",ok?@"ok":@"失败",url.lastPathComponent,NSDate.timeIntervalSinceReferenceDate-began,e.localizedDescription?:@"",e.domain?:@"",(long)e.code].UTF8String);
  }}
  if(failed>errors.count)[errors addObject:[NSString stringWithFormat:@"另有 %lu 个文件导入失败",(unsigned long)(failed-errors.count)]];
  NSString*summary=[NSString stringWithFormat:@"已完成 %lu / %lu\n%@",(unsigned long)done,(unsigned long)selected.count,[errors componentsJoinedByString:@"\n"]];
  dispatch_async(dispatch_get_main_queue(),^{self.navigationItem.titleView=self.pages;self.busy=NO;[self reload];self.pendingImportMessage=summary;[self showPendingImportMessage];});
 });
}
- (void)documentPicker:(UIDocumentPickerViewController*)picker didPickDocumentsAtURLs:(NSArray<NSURL*>*)urls {
 if(self.pendingExports){[PMContentStore.shared cleanupExports:self.pendingExports];self.pendingExports=nil;[picker dismissViewControllerAnimated:YES completion:nil];return;}
 if(picker==self.artPicker){NSString *chapter=self.artChapter;self.artPicker=nil;self.artChapter=nil;if(!urls.count||self.busy)return;
  self.busy=YES;NSArray *files=[urls copy];dispatch_async(self.worker,^{NSUInteger count=0;NSString *failure=nil;
   for(NSURL *url in files){@autoreleasepool{BOOL access=[url startAccessingSecurityScopedResource];NSError *e=nil;if([PMContentStore.shared importChapterArt:url chapter:chapter error:&e])++count;else if(!failure)failure=[NSString stringWithFormat:@"%@：%@",url.lastPathComponent,e.localizedDescription];if(access)[url stopAccessingSecurityScopedResource];}}
   dispatch_async(dispatch_get_main_queue(),^{self.busy=NO;[self reload];self.pendingImportMessage=[NSString stringWithFormat:@"OS 贴图已导入 %lu/%lu%@%@",(unsigned long)count,(unsigned long)files.count,failure?@"\n":@"",failure?:@""];[self showPendingImportMessage];});});return;
 }
 if(picker==self.scriptPicker){
  NSString *chapter=self.scriptChapter;self.scriptPicker=nil;self.scriptChapter=nil;NSURL *url=urls.firstObject;if(!url||self.busy)return;
  self.busy=YES;dispatch_async(self.worker,^{NSError *e=nil;BOOL access=[url startAccessingSecurityScopedResource];BOOL ok=[PMContentStore.shared setChapterScript:url chapter:chapter error:&e];if(access)[url stopAccessingSecurityScopedResource];
   dispatch_async(dispatch_get_main_queue(),^{self.busy=NO;[self reload];self.pendingImportMessage=ok?@"章节 OS 脚本已保存":(e.localizedDescription?:@"脚本导入失败");[self showPendingImportMessage];});});return;
 }
 if(picker==self.importPicker){if(!self.busy)[self importSelectedURLs:urls picker:picker];return;}
 // Other document pickers here are cover selection only; ignore stale import callbacks.
 if(self.busy||!urls.count||!self.imageID)return;
 self.busy=YES;NSString*imageID=self.imageID;BOOL imageIsChapter=self.imageIsChapter;self.imageID=nil;self.imageIsChapter=NO;NSArray<NSURL*>*selected=[urls copy];
 void (^start)(void)=^{if(imageID){NSURL*url=selected.firstObject;dispatch_async(self.worker,^{BOOL access=[url startAccessingSecurityScopedResource];UIImage*source=[UIImage imageWithContentsOfFile:url.path];if(access)[url stopAccessingSecurityScopedResource];dispatch_async(dispatch_get_main_queue(),^{if(!source){self.busy=NO;[self reload];[self message:@"无法读取封面图片"];return;}CGFloat aspect=imageIsChapter?1.35625:(16.0/9.0);PMImageCropController*crop=[[PMImageCropController alloc]initWithImage:source aspect:aspect completion:^(UIImage*result){self.busy=NO;if(result){NSError*saveError=nil;NSData*png=UIImagePNGRepresentation(result);BOOL saved=png&&[PMContentStore.shared replaceImageData:png identifier:imageID error:&saveError];[self reload];[self message:saved?@"封面已保存":(saveError.localizedDescription ?: @"封面保存失败")];}else[self reload];}];crop.allowsCompleteCover=YES;UINavigationController*nav=[[UINavigationController alloc]initWithRootViewController:crop];nav.modalPresentationStyle=UIModalPresentationFullScreen;[self presentViewController:nav animated:YES completion:nil];});});return;}};
 if(picker.presentingViewController)[picker dismissViewControllerAnimated:YES completion:start];else start();
}
- (void)export:(NSString*)identifier chapter:(BOOL)chapter {if(self.busy)return;self.busy=YES;[self setOperation:chapter?@"正在导出章节包":@"正在导出谱面包"];[self reload];dispatch_async(self.worker,^{NSError*e=nil;NSURL*url=nil;@autoreleasepool{url=chapter?[PMContentStore.shared exportChapter:identifier error:&e]:[PMContentStore.shared exportSong:identifier error:&e];}dispatch_async(dispatch_get_main_queue(),^{self.busy=NO;[self reload];if(!url){[self message:e.localizedDescription];return;}UIDocumentPickerViewController*p=[[UIDocumentPickerViewController alloc]initForExportingURLs:@[url] asCopy:YES];self.pendingExports=@[url];p.delegate=self;[self presentViewController:p animated:YES completion:nil];});});}
- (void)apply {if(self.busy)return;NSDictionary*r=[PMHookBackend contentCommand:@"apply" identifier:@"" slot:0];if([r[@"ok"] boolValue])[(self.navigationController.presentingViewController ?: self) dismissViewControllerAnimated:YES completion:nil];else[self message:r[@"message"]];}
@end
void PMShowContent(UIView*source,BOOL chapters){UIViewController*presenter=source.window.rootViewController;if(!presenter)return;while(presenter.presentedViewController)presenter=presenter.presentedViewController;PMContentController*c=[[PMContentController alloc]initWithStyle:UITableViewStyleInsetGrouped];UINavigationController*nav=[[UINavigationController alloc]initWithRootViewController:c];nav.modalPresentationStyle=UIModalPresentationFullScreen;[presenter presentViewController:nav animated:YES completion:^{c.pages.selectedSegmentIndex=chapters?1:0;[c reload];}];}
