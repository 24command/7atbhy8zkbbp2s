#import "PMTrashUI.h"
#import "PMContentStore.h"

#include "PMTrashUIBulk.hpp"

using TrashRow = pmtrash::Entry<NSString *>;
using TrashRows = std::vector<TrashRow>;
struct TrashTokenLess {
    bool operator()(NSString *a, NSString *b) const { return [a compare:b options:NSLiteralSearch] == NSOrderedAscending; }
};
using TrashTokens = std::set<NSString *, TrashTokenLess>;

@interface PMTrashController : UITableViewController {
    TrashRows _rows;
    TrashTokens _selected;
}
@property(nonatomic, copy) void (^didRestore)(void);
@property(nonatomic) BOOL selecting;
@property(nonatomic) BOOL busy;
@end

@implementation PMTrashController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"回收站";
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(close)];
    [self showEntries:[PMContentStore.shared trashItems] completed:TrashTokens{}];
}

- (void)close {
    if (!self.busy) [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)showEntries:(NSArray<NSDictionary *> *)entries completed:(const TrashTokens&)completed {
    _rows.clear();
    for (NSDictionary *entry in entries) {
        _rows.push_back({entry[@"token"], entry[@"title"], (bool)[entry[@"restorable"] boolValue]});
    }
    pmtrash::refreshSelection(_rows, _selected, completed);
    if (!entries.count) self.selecting = NO;
    UILabel *empty = [UILabel new];
    empty.text = @"回收站为空";
    empty.textAlignment = NSTextAlignmentCenter;
    self.tableView.backgroundView = entries.count ? nil : empty;
    [self.tableView reloadData];
    [self updateControls];
}

- (TrashRows)selectedEntriesForRestore:(BOOL)restore {
    return pmtrash::selectedEntries(_rows, _selected, restore);
}

- (void)updateControls {
    self.navigationItem.leftBarButtonItem.enabled = !self.busy;
    self.navigationController.modalInPresentation = self.busy;
    self.tableView.allowsSelection = !self.busy;
    UIBarButtonItem *mode = [[UIBarButtonItem alloc] initWithTitle:self.selecting ? @"完成" : @"选择" style:UIBarButtonItemStylePlain target:self action:@selector(toggleSelection)];
    mode.enabled = _rows.size() > 0 && !self.busy;
    self.navigationItem.rightBarButtonItem = mode;
    self.navigationItem.prompt = self.busy ? @"正在处理回收站…" : nil;
    [self.navigationController setToolbarHidden:!self.selecting animated:NO];
    if (!self.selecting) return;

    NSUInteger count = _selected.size();
    if (!self.busy) self.navigationItem.prompt = [NSString stringWithFormat:@"已选择 %lu 项", (unsigned long)count];
    UIBarButtonItem *all = [[UIBarButtonItem alloc] initWithTitle:count == _rows.size() ? @"取消全选" : @"全选" style:UIBarButtonItemStylePlain target:self action:@selector(toggleAll)];
    UIBarButtonItem *restore = [[UIBarButtonItem alloc] initWithTitle:@"恢复所选" style:UIBarButtonItemStylePlain target:self action:@selector(restoreSelected)];
    UIBarButtonItem *remove = [[UIBarButtonItem alloc] initWithTitle:@"永久删除所选" style:UIBarButtonItemStylePlain target:self action:@selector(deleteSelected)];
    all.enabled = !self.busy;
    restore.enabled = !self.busy && [self selectedEntriesForRestore:YES].size() > 0;
    remove.enabled = !self.busy && count > 0;
    remove.tintColor = UIColor.systemRedColor;
    self.toolbarItems = @[all, [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil], restore,
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil], remove];
}

- (void)toggleSelection {
    if (self.busy) return;
    self.selecting = !self.selecting;
    _selected.clear();
    [self.tableView reloadData];
    [self updateControls];
}

- (void)toggleAll {
    if (!self.selecting || self.busy) return;
    pmtrash::toggleAll(_rows, _selected);
    [self.tableView reloadData];
    [self updateControls];
}

- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section { return _rows.size(); }

- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path {
    UITableViewCell *cell = [table dequeueReusableCellWithIdentifier:@"trash"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"trash"];
    TrashRow entry = _rows[path.row];
    cell.textLabel.text = entry.title;
    cell.textLabel.numberOfLines = 2;
    cell.detailTextLabel.text = entry.restorable ? @"可恢复或永久删除" : @"旧版回收资源（缺少元数据），仅可永久删除";
    cell.accessoryType = _selected.count(entry.token) ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return cell;
}

- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path {
    [table deselectRowAtIndexPath:path animated:YES];
    if (self.busy) return;
    TrashRow entry = _rows[path.row];
    if (self.selecting) {
        if (!_selected.erase(entry.token)) _selected.insert(entry.token);
        [table reloadRowsAtIndexPaths:@[path] withRowAnimation:UITableViewRowAnimationNone];
        [self updateControls];
        return;
    }
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:entry.title message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    if (entry.restorable) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"恢复" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action){
            [self processEntries:TrashRows{entry} restore:YES];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"永久删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
        [self confirmEntries:TrashRows{entry} restore:NO];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = table;
    sheet.popoverPresentationController.sourceRect = [table rectForRowAtIndexPath:path];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)restoreSelected { [self confirmEntries:[self selectedEntriesForRestore:YES] restore:YES]; }
- (void)deleteSelected { [self confirmEntries:[self selectedEntriesForRestore:NO] restore:NO]; }

- (void)confirmEntries:(TrashRows)entries restore:(BOOL)restore {
    if (self.busy || entries.empty()) return;
    NSString *scope = entries.size() == 1 ? entries.front().title : [NSString stringWithFormat:@"%lu 项", (unsigned long)entries.size()];
    NSString *message = restore ? [NSString stringWithFormat:@"将恢复：%@。", scope] : [NSString stringWithFormat:@"将永久删除：%@。删除后无法恢复。", scope];
    if (restore && _selected.size() > entries.size()) {
        message = [message stringByAppendingFormat:@"\n%lu 项缺少元数据，将留在回收站。", (unsigned long)(_selected.size() - entries.size())];
    }
    UIAlertController *ask = [UIAlertController alertControllerWithTitle:restore ? @"确认恢复" : @"确认永久删除" message:message preferredStyle:UIAlertControllerStyleAlert];
    [ask addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [ask addAction:[UIAlertAction actionWithTitle:restore ? @"恢复" : @"永久删除" style:restore ? UIAlertActionStyleDefault : UIAlertActionStyleDestructive handler:^(UIAlertAction *action){
        [self processEntries:entries restore:restore];
    }]];
    [self presentViewController:ask animated:YES completion:nil];
}

- (void)processEntries:(TrashRows)entries restore:(BOOL)restore {
    if (self.busy || entries.empty()) return;
    self.busy = YES;
    [self updateControls];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray *reasons = [NSMutableArray new];
        auto report = [&](const TrashRow& row, BOOL ok, NSError *error) {
            if (!ok && reasons.count < 5) [reasons addObject:[NSString stringWithFormat:@"%@：%@", row.title, error.localizedDescription ?: @"操作失败"]];
            return (bool)ok;
        };
        auto completed = pmtrash::apply<TrashTokens>(entries, restore, [&](const TrashRow& row) { @autoreleasepool {
            NSError *error = nil;
            BOOL ok = [PMContentStore.shared restoreTrash:row.token error:&error];
            return report(row, ok, error);
        }}, [&](const TrashRow& row) { @autoreleasepool {
            NSError *error = nil;
            BOOL ok = [PMContentStore.shared deleteTrash:row.token error:&error];
            return report(row, ok, error);
        }});
        NSArray *remaining = [PMContentStore.shared trashItems];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.busy = NO;
            [self showEntries:remaining completed:completed];
            if (restore && completed.size() && self.didRestore) self.didRestore();
            if (!reasons.count) return;
            NSString *summary = [NSString stringWithFormat:@"成功 %lu 项，失败 %lu 项", (unsigned long)completed.size(), (unsigned long)(entries.size() - completed.size())];
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:summary message:[reasons componentsJoinedByString:@"\n"] preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:nil]];
            [self presentViewController:alert animated:YES completion:nil];
        });
    });
}
@end

void PMShowTrash(UIViewController *presenter, void (^didRestore)(void)) {
    PMTrashController *controller = [[PMTrashController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    controller.didRestore = didRestore;
    [presenter presentViewController:[[UINavigationController alloc] initWithRootViewController:controller] animated:YES completion:nil];
}
