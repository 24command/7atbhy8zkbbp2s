#import "PMSongSearchPanel.h"
#import "PMSongSearchArt.h"
#import "PMSongSearchIndex.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

static void PMPanelAnimate(NSTimeInterval duration, void (^changes)(void), void (^done)(BOOL)) {
    if (UIAccessibilityIsReduceMotionEnabled()) duration = 0;
    [UIView animateWithDuration:duration delay:0 options:UIViewAnimationOptionBeginFromCurrentState |
        UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
        animations:changes completion:done];
}

@interface PMSongSearchPanel () <UITextFieldDelegate, UITableViewDataSource, UITableViewDelegate>
@end

@implementation PMSongSearchPanel {
    PMSongSearchArt *_tile, *_header, *_clear, *_collapse, *_body;
    UITextField *_input;
    UILabel *_summary, *_empty;
    UITableView *_table;
    CGRect _keyboardScreenFrame;
    CFTimeInterval _lastClick;
    PMSongSearchArt *_glass;
    NSArray<NSDictionary *> *_rows;
    PMSongSearchIndex *_index;
    dispatch_queue_t _worker;
    NSUInteger _revision;
    BOOL _expanded, _closing, _bodyShown, _searching, _selecting;
    CGFloat _unit;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) [self setupPanel];
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) [self setupPanel];
    return self;
}

- (PMSongSearchArt *)art:(NSString *)kind inView:(UIView *)parent tag:(NSString *)tag
                   label:(NSString *)label action:(SEL)action {
    PMSongSearchArt *view = [[PMSongSearchArt alloc] initWithFrame:CGRectZero];
    view.kind = kind;
    view.slant = _slant;
    view.accessibilityIdentifier = [@"songsearch." stringByAppendingString:tag];
    view.isAccessibilityElement = label != nil;
    if (label) {
        view.accessibilityLabel = label;
        view.accessibilityTraits = UIAccessibilityTraitButton;
    }
    if (action) [view addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [parent addSubview:view];
    return view;
}

- (void)setupPanel {
    self.accessibilityIdentifier = @"songsearch.root";
    self.backgroundColor = UIColor.clearColor;
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _slant = 0.267949;
    _songs = _rows = @[];
    _worker = dispatch_queue_create("phimod.songsearch", DISPATCH_QUEUE_SERIAL);
    _body = [self art:@"ResultSheet" inView:self tag:@"resultPanel" label:nil action:NULL];

    _body.alpha = 0;
    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _table.accessibilityIdentifier = @"songsearch.results";
    _table.backgroundColor = UIColor.clearColor;
    _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    _table.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    _table.showsVerticalScrollIndicator = NO;
    _table.estimatedRowHeight = 0;
    _table.delegate = self;
    _table.dataSource = self;
    [_table registerClass:PMSongSearchRow.class forCellReuseIdentifier:@"song"];
    [_body addSubview:_table];
    _summary = [[UILabel alloc] init];
    _summary.accessibilityIdentifier = @"songsearch.summary";
    _empty = [[UILabel alloc] init];
    _empty.accessibilityIdentifier = @"songsearch.empty";
    _empty.textAlignment = NSTextAlignmentCenter;
    UIColor *muted = [UIColor colorWithRed:198/255.0 green:201/255.0 blue:204/255.0 alpha:1];
    _summary.textColor = _empty.textColor = muted;
    [_body addSubview:_summary];
    [_body addSubview:_empty];

    _header = [self art:@"Header" inView:self tag:@"header" label:nil action:@selector(focusInput)];
    _header.clipsToBounds = YES;
    _header.alpha = 0;
    _glass = [self art:@"glass" inView:_header tag:@"glass" label:nil action:NULL];
    _glass.userInteractionEnabled = NO;
    _input = [[UITextField alloc] init];
    _input.accessibilityIdentifier = @"songsearch.input";
    _input.accessibilityLabel = @"输入歌名或曲师";
    _input.attributedPlaceholder = [[NSAttributedString alloc] initWithString:@"歌名 / 曲师"
        attributes:@{NSForegroundColorAttributeName:muted}];
    _input.textColor = _input.tintColor = UIColor.whiteColor;
    _input.returnKeyType = UIReturnKeySearch;
    _input.autocorrectionType = UITextAutocorrectionTypeNo;
    _input.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _input.spellCheckingType = UITextSpellCheckingTypeNo;
    _input.smartQuotesType = UITextSmartQuotesTypeNo;
    _input.smartDashesType = UITextSmartDashesTypeNo;
    _input.delegate = self;
    [_input addTarget:self action:@selector(inputChanged) forControlEvents:UIControlEventEditingChanged];
    [_header addSubview:_input];
    _clear = [self art:@"clear" inView:_header tag:@"clear" label:@"清空搜索" action:@selector(clearQuery)];
    _collapse = [self art:@"collapse" inView:_header tag:@"collapse" label:@"收起搜索" action:@selector(collapseFromButton)];
    _tile = [self art:@"ToolbarTile" inView:self tag:@"open" label:@"搜索歌曲" action:@selector(expandPanel)];
    _clear.alpha = 0;
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    [center addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillChangeFrameNotification object:nil];
    [center addObserver:self selector:@selector(keyboardChanged:) name:UIKeyboardWillHideNotification object:nil];
}

- (void)setToolbarAnchor:(CGRect)anchor {
    if (CGRectEqualToRect(_toolbarAnchor, anchor)) return;
    _toolbarAnchor = anchor;
    [self setNeedsLayout];
}

- (void)setSwitchBounds:(CGRect)bounds {
    if (CGRectEqualToRect(_switchBounds,bounds)) return;
    _switchBounds=bounds;
    [self setNeedsLayout];
}

- (void)setSlant:(CGFloat)value {
    if (!isfinite(value) || value < 0 || value == _slant) return;
    _slant = value;
    for (PMSongSearchArt *art in @[_tile, _header, _clear, _collapse, _body, _glass]) art.slant = value;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    if (w <= 0 || h <= 0) return;
    UIEdgeInsets safe = self.safeAreaInsets;
    CGFloat u = MAX(0.5, MIN(w / 1120, h / 630));
    if (_unit != u) {
        _unit = u;
        _input.font = _empty.font = PMSearchFont(20*u);
        _summary.font = PMSearchFont(14*u);
        _table.rowHeight = 64*u;
    }
    BOOL anchored = !CGRectIsEmpty(_toolbarAnchor);
    CGFloat base = anchored ? MIN(90*u, MAX(48*u, _toolbarAnchor.size.height)) : 66*u;
    CGFloat bar = base * .84, inset = (base - bar) / 2;
    CGFloat y = (anchored ? CGRectGetMinY(_toolbarAnchor) : MAX(safe.top, 6*u)) + inset;
    CGFloat x = (anchored ? CGRectGetMaxX(_toolbarAnchor) : 552*u) - (bar + inset)*_slant;
    CGFloat left = safe.left + 8*u, right = w - safe.right - 10*u;
    CGFloat tile = 1.5*bar;
    x = MAX(left, MIN(x, right - tile));
    if (!CGRectIsEmpty(_switchBounds)) {
        CGRect avoid = CGRectInset(_switchBounds,-6*u,-4*u);
        if (CGRectIntersectsRect(CGRectMake(x,y,tile,bar),avoid)) {
            if (CGRectGetMaxX(avoid)+tile <= right) x=CGRectGetMaxX(avoid);
            else y=CGRectGetMaxY(avoid);
        }
    }
    _tile.frame = CGRectMake(x, y, tile, bar);
    CGFloat edge = MIN(right, MAX(x + 220*u, w - safe.right - 310*u));
    CGFloat width = MIN(350*u, MAX(220*u, edge - x));
    width = MIN(width, MAX(0, right - left));
    CGFloat start = MIN(x, right - width);
    _header.frame = CGRectMake(_expanded ? start : x, y, _expanded ? width : tile, bar);
    _glass.frame = CGRectMake(14*u, 0, 32*u, bar);
    _input.frame = CGRectMake(56*u, 0, MAX(40*u, width - 158*u), bar);
    _clear.frame = CGRectMake(width - 100*u, 0, 42*u, bar);
    _collapse.frame = CGRectMake(width - 58*u, 0, 42*u, bar);

    // Keyboard changes constrain the list only. The reference unit stays fixed.
    CGRect keyboard = !self.window || CGRectIsEmpty(_keyboardScreenFrame) ? CGRectZero : CGRectIntersection(self.bounds, [self convertRect:_keyboardScreenFrame
        fromCoordinateSpace:self.window.screen.coordinateSpace]);
    CGFloat bottom = h - safe.bottom;
    if (!CGRectIsEmpty(keyboard)) bottom = MIN(bottom, CGRectGetMinY(keyboard));
    CGFloat available = MAX(0, bottom - y - bar - 12*u);
    CGFloat height = _bodyShown ? MIN(available, (30 + 64*MAX(1, MIN(6, (NSInteger)_rows.count)))*u) : 0;
    CGFloat cut = MIN(height*_slant, MAX(0, start - left));
    CGFloat bw = MAX(0, width + cut - bar*_slant);
    _body.frame = CGRectMake(start - cut, y + bar, bw, height);
    _summary.frame = CGRectMake(cut + 22*u, 0, MAX(0, width - 44*u), 30*u);
    _table.frame = CGRectMake(0, 30*u, bw, MAX(0, height - 30*u));
    _empty.frame = CGRectMake(cut + 10*u, 30*u, MAX(0, width - cut - 20*u), _table.bounds.size.height);
}

- (BOOL)containsPoint:(CGPoint)point inSheet:(UIView *)sheet {
    CGPoint p = [sheet convertPoint:point fromView:self];
    CGSize size = sheet.bounds.size;
    return CGRectContainsPoint(sheet.bounds, p) && p.x >= (size.height - p.y)*_slant &&
           p.x <= size.width - p.y*_slant;
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (![super pointInside:point withEvent:event]) return NO;
    return _expanded || _closing || (_tile.enabled && [self containsPoint:point inSheet:_tile]);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (!hit) return nil;
    if (_closing) return self;
    if (!_expanded) return _tile;
    if ([self containsPoint:point inSheet:_header] ||
        (_bodyShown && [self containsPoint:point inSheet:_body])) return hit;
    return self;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    CGPoint p = [touches.anyObject locationInView:self];
    if (_expanded && ![self containsPoint:p inSheet:_header] &&
        !(_bodyShown && [self containsPoint:p inSheet:_body])) [self collapsePanel];
}

- (void)playClick {
    CFTimeInterval now = CACurrentMediaTime();
    if (!_clickSound || now - _lastClick < .05) return;
    _lastClick = now;
    _clickSound();
}

- (void)updateControls {
    _input.enabled = _expanded && !_selecting;
    _clear.enabled = _input.enabled && _input.text.length > 0;
    _table.userInteractionEnabled = _input.enabled && !_searching;
    _tile.enabled = !_expanded && !_closing && !_selecting;
    self.accessibilityViewIsModal = _expanded;
}

- (void)relayout {
    [self setNeedsLayout];
    [self layoutIfNeeded];
}

- (void)expandPanel {
    if (_expanded || _closing || _selecting) return;
    [self playClick];
    if (_willOpen) _willOpen();
    _expanded = YES;
    [self updateControls];
    PMPanelAnimate(.24, ^{
        self->_tile.alpha = 0;
        self->_header.alpha = 1;
        [self relayout];
    }, nil);
    [self focusInput];
    [self query];
}

- (void)collapsePanel {
    if (!_expanded) return;
    ++_revision;
    _expanded = _searching = _bodyShown = NO;
    _closing = YES;
    _keyboardScreenFrame = CGRectZero;
    [_input resignFirstResponder];
    [self updateControls];
    PMPanelAnimate(.19, ^{
        self->_tile.alpha = 1;
        self->_header.alpha = self->_body.alpha = 0;
        [self relayout];
    }, ^(BOOL finished) {
        self->_closing = NO;
        [self updateControls];
    });
}

- (void)collapseFromButton {
    if (!_expanded) return;
    [self playClick];
    [self collapsePanel];
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (!self.window) {
        _keyboardScreenFrame = CGRectZero;
        ++_revision;
        _expanded = _searching = _bodyShown = NO;
        _table.delegate = nil;
        _table.dataSource = nil;
        _input.delegate = nil;
        [NSNotificationCenter.defaultCenter removeObserver:self];
    }
}

- (void)keyboardChanged:(NSNotification *)note {
    if (!self.window || !_expanded) return;
    NSDictionary *info = note.userInfo;
    _keyboardScreenFrame = [note.name isEqualToString:UIKeyboardWillHideNotification] ? CGRectZero :
        [info[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    UIViewAnimationOptions curve = (UIViewAnimationOptions)([info[UIKeyboardAnimationCurveUserInfoKey] unsignedIntegerValue] << 16);
    [UIView animateWithDuration:[info[UIKeyboardAnimationDurationUserInfoKey] doubleValue] delay:0
        options:curve | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
        animations:^{ [self relayout]; } completion:nil];
}

- (void)focusInput {
    if (_expanded && !_selecting) [_input becomeFirstResponder];
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return NO;
}

- (BOOL)accessibilityPerformEscape {
    if (!_expanded) return NO;
    if (_input.isFirstResponder) [_input resignFirstResponder];
    else [self collapsePanel];
    return YES;
}

- (void)clearQuery {
    if (!_clear.enabled) return;
    [self playClick];
    _input.text = @"";
    [self inputChanged];
    [self focusInput];
}

- (void)inputChanged {
    if (!_expanded || _selecting) return;
    // Leave marked Chinese input intact until the IME commits it.
    NSString *text = _input.text;
    if (!_input.markedTextRange && text.length > 120) {
        NSRange last = [text rangeOfComposedCharacterSequenceAtIndex:120];
        _input.text = [text substringToIndex:last.location];
    }
    PMPanelAnimate(.14, ^{ self->_clear.alpha = self->_input.text.length ? 1 : 0; }, nil);
    _input.alpha = .82;
    PMPanelAnimate(.13, ^{ self->_input.alpha = 1; }, nil);
    [self query];
}

- (void)setSongs:(NSArray<NSDictionary *> *)songs {
    if (_songs == songs || [_songs isEqualToArray:songs]) return;
    _songs = [songs copy] ?: @[];
    // Publish an index on the main queue only for the current revision.
    _index = nil;
    if (_expanded && !_selecting) [self query];
}

static NSString *const PMRecentKey = @"PhiMod.SongSearch.recent";

+ (void)rememberSong:(NSDictionary *)song {
    NSString *identifier = song[@"id"];
    if (!identifier.length) return;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSMutableArray *ids = [[defaults stringArrayForKey:PMRecentKey] mutableCopy] ?: [NSMutableArray array];
    [ids removeObject:identifier];
    [ids insertObject:identifier atIndex:0];
    while (ids.count > 8) [ids removeLastObject];
    [defaults setObject:ids forKey:PMRecentKey];
}

- (NSArray<NSDictionary *> *)recentSongsIn:(NSArray<NSDictionary *> *)songs {
    NSMutableArray *rows = [NSMutableArray array];
    for (NSString *identifier in [NSUserDefaults.standardUserDefaults stringArrayForKey:PMRecentKey]) {
        for (NSDictionary *song in songs) {
            if ([identifier isEqualToString:song[@"id"]]) {
                [rows addObject:song];
                break;
            }
        }
        if (rows.count == 8) break;
    }
    return rows;
}

- (void)query {
    NSUInteger revision = ++_revision;
    NSString *query = [_input.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    _searching = YES;
    [self updateControls];
    _summary.text = @"搜索中…";
    if (!_rows.count) _empty.text = nil;
    _summary.alpha = _table.alpha = _empty.alpha = 1;
    if (query.length && !_bodyShown) [self showBody:YES];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, query.length ? 100*NSEC_PER_MSEC : 0), dispatch_get_main_queue(), ^{
        if (revision != self->_revision) return;
        NSArray *songs = self->_songs;
        PMSongSearchIndex *cached = self->_index;
        dispatch_async(self->_worker, ^{
            NSUInteger total = 0;
            NSArray *rows;
            PMSongSearchIndex *index = cached;
            if (!query.length) {
                rows = [self recentSongsIn:songs];
            } else {
                if (!index) index = [[PMSongSearchIndex alloc] initWithSongs:songs];
                rows = [index search:query total:&total];
            }
            dispatch_async(dispatch_get_main_queue(), ^{
                if (revision != self->_revision) return;
                self->_index = index;
                void (^apply)(BOOL) = ^(BOOL finished) {
                    if (revision != self->_revision) return;
                    [self displayRows:rows total:total recent:!query.length];
                };
                if (self->_bodyShown && self->_rows.count) {
                    PMPanelAnimate(.07, ^{
                        self->_summary.alpha = .65;
                        self->_table.alpha = self->_empty.alpha = 0;
                    }, apply);
                } else apply(YES);
            });
        });
    });
}

- (void)showBody:(BOOL)show {
    NSTimeInterval duration = show == _bodyShown ? .18 : (show ? .22 : .15);
    _bodyShown = show;
    PMPanelAnimate(duration, ^{
        self->_body.alpha = show ? 1 : 0;
        [self relayout];
    }, nil);
}

- (void)displayRows:(NSArray *)rows total:(NSUInteger)total recent:(BOOL)recent {
    _rows = rows;
    _searching = NO;
    [self updateControls];
    if (recent) _summary.text = @"歌曲搜索";
    else if (!total) _summary.text = @"搜索结果";
    else if (total > rows.count) _summary.text = [NSString stringWithFormat:@"找到 %lu 首 · 显示前 %lu 首",
        (unsigned long)total, (unsigned long)rows.count];
    else _summary.text = [NSString stringWithFormat:@"找到 %lu 首", (unsigned long)total];
    _empty.hidden = rows.count > 0;
    _empty.text = recent ? @"输入歌名或曲师" : @"没有找到歌曲";
    [_table reloadData];
    [_table setContentOffset:CGPointZero animated:NO];
    [self showBody:!recent || rows.count > 0];
    _table.alpha = _empty.alpha = 0;
    PMPanelAnimate(.15, ^{ self->_summary.alpha = self->_table.alpha = self->_empty.alpha = 1; }, nil);
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    // Keep the rows aligned to the fixed sloped sheet without observing the table.
    if (scrollView == _table)
        for (UITableViewCell *cell in _table.visibleCells) [cell setNeedsLayout];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return _rows.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)path {
    PMSongSearchRow *cell = [tableView dequeueReusableCellWithIdentifier:@"song" forIndexPath:path];
    cell.song = _rows[path.row];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)path {
    if (!_expanded || _selecting || _searching || (NSUInteger)path.row >= _rows.count) return;
    NSDictionary *song = _rows[path.row];
    [self playClick];
    _selecting = YES;
    [_input resignFirstResponder];
    [self updateControls];
    _summary.text = @"正在选曲…";
    __weak PMSongSearchPanel *weakPanel = self;
    __block BOOL handled = NO;
    void (^complete)(BOOL) = ^(BOOL success) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (handled) return;
            handled = YES;
            if (success) [PMSongSearchPanel rememberSong:song];
            PMSongSearchPanel *panel = weakPanel;
            if (!panel) return;
            panel->_selecting = NO;
            [panel updateControls];
            [panel->_table deselectRowAtIndexPath:path animated:NO];
            if (!panel->_expanded) return;
            if (success) {
                [panel collapsePanel];
                UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification,
                    [@"已选择 " stringByAppendingString:song[@"title"] ?: @""]);
            } else {
                panel->_summary.text = @"选曲未完成，请重试";
                UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, panel->_summary.text);
            }
        });
    };
    if (_selectSong) _selectSong(song, complete);
    else complete(NO);
}

@end
