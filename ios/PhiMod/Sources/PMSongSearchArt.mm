#import "PMSongSearchArt.h"
#import <CoreText/CoreText.h>
#import <QuartzCore/QuartzCore.h>

UIFont *PMSearchFont(CGFloat size) {
    static UIFont *base;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSBundle *bundle = [NSBundle bundleForClass:PMSongSearchArt.class];
        NSURL *url = [bundle URLForResource:@"search" withExtension:@"ttf"];
        if (!url) return;
        CGDataProviderRef provider = CGDataProviderCreateWithURL((__bridge CFURLRef)url);
        if (!provider) return;
        CGFontRef face = CGFontCreateWithDataProvider(provider);
        CGDataProviderRelease(provider);
        if (!face) return;
        base = (__bridge_transfer UIFont *)CTFontCreateWithGraphicsFont(face, 18, nullptr, nullptr);
        CGFontRelease(face);
    });
    return [base fontWithSize:size] ?: [UIFont systemFontOfSize:size];
}

static UIColor *PMInk(BOOL muted) {
    return muted ? [UIColor colorWithRed:198/255.0 green:201/255.0 blue:204/255.0 alpha:1]
                 : [UIColor colorWithRed:247/255.0 green:248/255.0 blue:249/255.0 alpha:1];
}

static void PMLine(CGContextRef c, CGFloat x, CGFloat y, CGFloat endX, CGFloat endY) {
    CGContextMoveToPoint(c, x, y);
    CGContextAddLineToPoint(c, endX, endY);
}

static void PMGlass(CGContextRef c, CGFloat x, CGFloat y, CGFloat unit, BOOL tile, CGFloat scale) {
    [(tile ? [UIColor colorWithWhite:17/255.0 alpha:1] : PMInk(NO)) setStroke];
    CGContextSetLineCap(c, kCGLineCapRound);
    CGContextSetLineWidth(c, MAX(1.5/scale, 1.2*unit));
    CGFloat d = unit * (tile ? 1.35 : 1);
    CGContextStrokeEllipseInRect(c, CGRectMake(x-9*d, y-9*d, 14*d, 14*d));
    PMLine(c, x+3*d, y+3*d, x+9*d, y+9*d);
    CGContextStrokePath(c);
}

static char PMOffsetContext;

@implementation PMSongSearchArt {
    CAShapeLayer *_ownMask;
    __weak UITableView *_results;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.opaque = NO;
        self.backgroundColor = UIColor.clearColor;
        self.contentMode = UIViewContentModeRedraw;
        _slant = 0.267949;
    }
    return self;
}

- (void)setKind:(NSString *)kind {
    _kind = [kind copy];
    [self setNeedsLayout];
    [self setNeedsDisplay];
}
- (void)setSlant:(CGFloat)slant {
    _slant = slant;
    [self setNeedsLayout];
    [self setNeedsDisplay];
}
- (void)setText:(NSString *)text {
    _text = [text copy];
    [self setNeedsDisplay];
}
- (void)setHighlighted:(BOOL)value {
    [super setHighlighted:value];
    [self setNeedsDisplay];
}
- (void)setSelected:(BOOL)value {
    [super setSelected:value];
    [self setNeedsDisplay];
}

// The sloped edges stay fixed while the table scrolls underneath them.
- (void)didAddSubview:(UIView *)view {
    [super didAddSubview:view];
    if ([_kind isEqualToString:@"ResultSheet"] && [view isKindOfClass:UITableView.class] && !_results) {
        _results = (UITableView *)view;
        [_results addObserver:self forKeyPath:@"contentOffset" options:0 context:&PMOffsetContext];
    }
}
- (void)willRemoveSubview:(UIView *)view {
    if (view == _results) {
        [_results removeObserver:self forKeyPath:@"contentOffset" context:&PMOffsetContext];
        _results = nil;
    }
    [super willRemoveSubview:view];
}
- (void)dealloc {
    [_results removeObserver:self forKeyPath:@"contentOffset" context:&PMOffsetContext];
}
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context == &PMOffsetContext) {
        for (UITableViewCell *cell in _results.visibleCells) [cell setNeedsLayout];
    } else {
        [super observeValueForKeyPath:keyPath ofObject:object change:change context:context];
    }
}
- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.layer.mask && self.layer.mask != _ownMask) return;
    if (![_kind isEqualToString:@"Header"] && ![_kind isEqualToString:@"ResultSheet"] && ![_kind isEqualToString:@"ToolbarTile"]) {
        self.layer.mask = nil;
        return;
    }
    CGFloat w = self.bounds.size.width, h = self.bounds.size.height;
    CGFloat cut = MIN(w, MAX(0, h * _slant));
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(cut, 0)];
    [path addLineToPoint:CGPointMake(w, 0)];
    [path addLineToPoint:CGPointMake(w - cut, h)];
    [path addLineToPoint:CGPointMake(0, h)];
    [path closePath];
    CAShapeLayer *mask = _ownMask ?: [CAShapeLayer layer];
    mask.frame = self.bounds;
    mask.path = path.CGPath;
    _ownMask = mask;
    if (self.layer.mask != mask) self.layer.mask = mask;
}

- (BOOL)pointInside:(CGPoint)p withEvent:(UIEvent *)event {
    if (![super pointInside:p withEvent:event]) return NO;
    if (![self.layer.mask isKindOfClass:CAShapeLayer.class]) return YES;
    CAShapeLayer *mask = (CAShapeLayer *)self.layer.mask;
    return !mask.path || CGPathContainsPoint(mask.path, nullptr, p, false);
}

- (void)drawRect:(CGRect)rect {
    CGRect b = self.bounds;
    CGFloat h = CGRectGetHeight(b), x = CGRectGetMidX(b), y = CGRectGetMidY(b);
    CGContextRef c = UIGraphicsGetCurrentContext();
    if ([_kind isEqualToString:@"Sheet"]) return; // Transparent container.
    BOOL header = [_kind isEqualToString:@"Header"];
    if (header || [_kind isEqualToString:@"ResultSheet"]) {
        [[UIColor colorWithWhite:0 alpha:header ? 0x99/255.0 : 0x54/255.0] setFill];
        UIRectFill(b);
    } else if ([_kind isEqualToString:@"RowBackground"]) {
        CGFloat alpha = self.highlighted ? 48 : (self.selected ? 24 : 0);
        [[UIColor colorWithWhite:1 alpha:alpha/255] setFill];
        UIRectFill(b);
        if (self.selected) {
            [PMInk(NO) setFill];
            UIRectFill(CGRectMake(0, h*12/64, h*2/64, h*40/64));
        }
    } else {
        BOOL tile = [_kind isEqualToString:@"ToolbarTile"];
        BOOL clear = [_kind isEqualToString:@"clear"];
        BOOL collapse = [_kind isEqualToString:@"collapse"];
        CGFloat unit = tile ? h/55.44 : b.size.width/([_kind isEqualToString:@"glass"] ? 32 : 42);
        CGContextSetLineCap(c, kCGLineCapRound);
        CGContextSetLineWidth(c, MAX(1.5 / self.contentScaleFactor, unit * (clear || collapse ? 1.3 : 1.2)));
        [PMInk(!self.highlighted) setStroke];
        if (clear) {
            CGFloat d = 6 * unit;
            PMLine(c, x-d, y-d, x+d, y+d);
            PMLine(c, x+d, y-d, x-d, y+d);
        } else if (collapse) {
            PMLine(c, x+3*unit, y-8*unit, x-4*unit, y);
            PMLine(c, x-4*unit, y, x+3*unit, y+8*unit);
        } else if (tile || [_kind isEqualToString:@"glass"]) {
            if (tile) {
                [UIColor.whiteColor setFill];
                UIRectFill(b);
            }
            if (tile && self.highlighted) {
                [[UIColor colorWithWhite:0 alpha:32/255.0] setFill];
                UIRectFillUsingBlendMode(b, kCGBlendModeNormal);
            }
            PMGlass(c, x, y, unit, tile, self.contentScaleFactor);
        }
        CGContextStrokePath(c);
    }
    if (_text.length) {
        NSDictionary *attrs = @{NSFontAttributeName:PMSearchFont(14), NSForegroundColorAttributeName:PMInk(NO)};
        CGSize size = [_text sizeWithAttributes:attrs];
        [_text drawAtPoint:CGPointMake(x-size.width/2, y-size.height/2) withAttributes:attrs];
    }
}
@end

static void PMDrawLevel(NSString *text, CGFloat x, CGFloat baseline, CGFloat size, BOOL muted) {
    UIFont *font = PMSearchFont(size);
    NSDictionary *attrs = @{NSFontAttributeName:font, NSForegroundColorAttributeName:PMInk(muted)};
    CGFloat width = [text sizeWithAttributes:attrs].width;
    [text drawAtPoint:CGPointMake(x-width/2, baseline-font.ascender) withAttributes:attrs];
}

@interface PMSongLevels : UIView
@property(nonatomic, copy) NSString *levels;
@end

@implementation PMSongLevels
- (void)setLevels:(NSString *)levels {
    _levels = [levels copy];
    [self setNeedsDisplay];
}
- (void)drawRect:(CGRect)rect {
    if (!_levels.length) return;
    CGContextRef c = UIGraphicsGetCurrentContext();
    CGContextScaleCTM(c, self.bounds.size.width/76, self.bounds.size.height/62);
    if ([_levels isEqualToString:@"未解锁"]) {
        [PMInk(YES) setStroke];
        CGContextSetLineWidth(c, 1.2);
        UIBezierPath *lock = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(32,20,12,11) cornerRadius:1];
        CGContextAddPath(c, lock.CGPath);
        CGContextStrokePath(c);
        CGContextTranslateCTM(c, 38, 21.5);
        CGContextSaveGState(c);
        CGContextScaleCTM(c, 1, 9.5/4);
        CGContextAddArc(c, 0, 0, 4, M_PI, 2*M_PI, 0);
        CGContextRestoreGState(c);
        CGContextStrokePath(c);
        PMDrawLevel(_levels, 0, 25.5, 11, YES);
        return;
    }
    static NSRegularExpression *pattern;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        pattern = [NSRegularExpression regularExpressionWithPattern:
            @"(?i)\\b(EZ|HD|IN|AT)\\s*([0-9]+(?:\\.[0-9]+)?\\+?|[?—-])" options:0 error:nullptr];
    });
    NSArray<NSTextCheckingResult *> *matches = [pattern matchesInString:_levels options:0 range:NSMakeRange(0,_levels.length)];
    if (!matches.count) {
        NSMutableParagraphStyle *style = [NSMutableParagraphStyle new];
        style.alignment = NSTextAlignmentCenter;
        style.lineBreakMode = NSLineBreakByTruncatingTail;
        UIFont *font = PMSearchFont(12);
        [_levels drawInRect:CGRectMake(0,31-font.ascender,76,ceil(font.lineHeight)+1)
             withAttributes:@{NSFontAttributeName:font, NSForegroundColorAttributeName:PMInk(YES), NSParagraphStyleAttributeName:style}];
        return;
    }
    BOOL compact = matches.count > 2;
    for (NSUInteger i = 0; i < MIN(matches.count, 4u); ++i) {
        NSTextCheckingResult *m = matches[i];
        CGFloat x = 19 + 38*(i%2), top = 31*(i/2);
        PMDrawLevel([_levels substringWithRange:[m rangeAtIndex:2]], x, compact ? top+19 : 30, compact ? 20 : 22, NO);
        PMDrawLevel([_levels substringWithRange:[m rangeAtIndex:1]].uppercaseString, x, compact ? top+31 : 43, 10, YES);
    }
}
@end

@implementation PMSongSearchRow {
    PMSongSearchArt *_backing;
    UILabel *_titleLabel, *_artistLabel;
    PMSongLevels *_levels;
}
- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)identifier {
    if ((self = [super initWithStyle:style reuseIdentifier:identifier])) {
        self.backgroundColor = UIColor.clearColor;
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        self.isAccessibilityElement = YES;
        _backing = [PMSongSearchArt new];
        _backing.kind = @"RowBackground";
        _backing.userInteractionEnabled = NO;
        [self.contentView addSubview:_backing];
        _titleLabel = [UILabel new];
        _artistLabel = [UILabel new];
        _titleLabel.textColor = PMInk(NO);
        _artistLabel.textColor = PMInk(YES);
        [_backing addSubview:_titleLabel];
        [_backing addSubview:_artistLabel];
        _levels = [PMSongLevels new];
        _levels.opaque = NO;
        _levels.backgroundColor = UIColor.clearColor;
        _levels.contentMode = UIViewContentModeRedraw;
        [_backing addSubview:_levels];
    }
    return self;
}
- (void)setSong:(NSDictionary<NSString *, NSString *> *)song {
    _song = [song copy];
    _titleLabel.text = _song[@"title"] ?: @"";
    _artistLabel.text = _song[@"artist"] ?: @"";
    _levels.levels = _song[@"difficulty"] ?: @"";
    self.accessibilityIdentifier = song ? [@"songsearch.result:" stringByAppendingString:_song[@"id"] ?: @""] : nil;
    self.accessibilityLabel = song ? [@[_titleLabel.text, _artistLabel.text, _levels.levels] componentsJoinedByString:@"，"] : nil;
    self.accessibilityHint = [_levels.levels isEqualToString:@"未解锁"] ? @"定位歌曲" : @"选择歌曲";
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGSize size = self.contentView.bounds.size;
    if (size.height <= 0 || size.width <= 0) return;
    CGFloat u = size.height/64;
    _backing.bounds = (CGRect){CGPointZero, size};
    _backing.center = CGPointMake(size.width/2, size.height/2);
    CGFloat left = 22*u, right = size.width-85*u;
    UIView *parent = self.superview;
    while (parent && ![parent isKindOfClass:PMSongSearchArt.class]) parent = parent.superview;
    PMSongSearchArt *sheet = (PMSongSearchArt *)parent;
    if ([sheet.kind isEqualToString:@"ResultSheet"]) {
        CGFloat height = sheet.bounds.size.height;
        CGFloat offset = [self convertPoint:CGPointZero toView:sheet].y;
        CGFloat shift = MIN(height, MAX(0, offset)) * sheet.slant;
        left += height * sheet.slant - shift;
        right -= shift;
    }
    CGFloat width = MAX(0, right-left-33*u);
    _titleLabel.font = PMSearchFont(18*u);
    _artistLabel.font = PMSearchFont(12*u);
    _titleLabel.frame = CGRectMake(left, 9*u, width, 26*u);
    _artistLabel.frame = CGRectMake(left, 36*u, width, 18*u);
    _levels.frame = CGRectMake(right, 0, 76*u, 62*u);
}
- (void)setSelected:(BOOL)selected animated:(BOOL)animated {
    [super setSelected:selected animated:animated];
    _backing.selected = selected;
}
- (void)setHighlighted:(BOOL)highlighted animated:(BOOL)animated {
    [super setHighlighted:highlighted animated:animated];
    _backing.highlighted = highlighted;
    CGFloat shift = self.contentView.bounds.size.height/32;
    [UIView animateWithDuration:UIAccessibilityIsReduceMotionEnabled() ? 0 : (highlighted ? .09 : .16)
                          delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseOut
                     animations:^{
        self->_backing.transform = highlighted ? CGAffineTransformMake(.985,0,0,.985,shift,0) : CGAffineTransformIdentity;
    } completion:nil];
}
- (void)prepareForReuse {
    [super prepareForReuse];
    [_backing.layer removeAllAnimations];
    _backing.transform = CGAffineTransformIdentity;
    _backing.highlighted = NO;
    _backing.selected = NO;
    self.song = nil;
}
@end
