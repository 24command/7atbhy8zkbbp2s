// Deliberately not an option on the general chapter/scene-transition API:
// a Skip must never bypass another owner's held load callback.
@interface PMTransitionMediaView (CoveredMovieSkip)
- (void)skipCoveredMovie;
@end
@implementation PMTransitionMediaView (CoveredMovieSkip)
- (void)skipCoveredMovie {
    if(![self owned] || ![self foreground] || self.load || !self.player ||
       self.player.currentItem.status==AVPlayerItemStatusFailed || _decodeFailed || _timeline.failed ||
       (_timeline.phase!=PMHeldTransition::Phase::Preparing && _timeline.phase!=PMHeldTransition::Phase::Playing))return;
    [self finish:YES]; // The same one-shot callback and opaque cut as natural end.
}
@end
BOOL PMPresentSkippableCoveredMovie(NSString *path, void (^done)(BOOL)) {
    if(!path.length || !PMPresentTransitionMedia(path,nil,0,-1,nil,nil,done))return NO;
    PMTransitionMediaView *view=(PMTransitionMediaView *)activeMedia;
    if(![view isKindOfClass:PMTransitionMediaView.class])return YES; // May already have completed.
    UIButton *skip=[UIButton buttonWithType:UIButtonTypeSystem];
    [skip setTitle:@"Skip / 继续" forState:UIControlStateNormal];
    skip.tintColor=UIColor.whiteColor;skip.backgroundColor=[UIColor colorWithWhite:.2 alpha:.85];
    [skip addTarget:view action:@selector(skipCoveredMovie) forControlEvents:UIControlEventTouchUpInside];
    skip.translatesAutoresizingMaskIntoConstraints=NO;[view addSubview:skip];
    [NSLayoutConstraint activateConstraints:@[[skip.trailingAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.trailingAnchor constant:-12],
        [skip.topAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.topAnchor constant:8],
        [skip.widthAnchor constraintEqualToConstant:112], [skip.heightAnchor constraintEqualToConstant:44]]];
    return YES;
}
