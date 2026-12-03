#pragma once
#include <stddef.h>
#ifdef __cplusplus
extern "C" {
#endif
/* On cards and nodes, challenge is 0 when unbound, otherwise a one-based index
   into page->challenges, including locked entries. A bound card keeps its song
   for presentation; activation uses the challenge and is inert when locked. */
typedef struct {int song,speech; double seconds;char speechHeading[192];char title[256], caption[1024];int challenge;
    /* Ordered C8 WaveDisplay bar heights in [0,1]. The 4.0.4 donor has 100 bars. */
    int waveformCount;
    float waveform[100];
    int songSuppressed;
} PMOSCard;
enum {PMOSFrame, PMOSImage, PMOSHotspot};
enum { PMOSMaxNodes = 256, PMOSMaxScreens = 32, PMOSScreenNameSize = 64 };
/* Optional layout motion. Times use the screen clock. bob is measured in node
   heights. tapScale is the peak multiplier and tapFlash the peak white opacity.
   A click uses the closest tapTime-bearing frame/node in its ancestry. */
typedef struct { double enter, bob, bobPeriod, tapTime, tapScale, tapFlash; } PMOSMotion;
/* Numeric tracks contain absolute normalized/local property values. Segment easing
   belongs to the left key. Cubic uses left.outTangent/right.inTangent in units
   per second; a cubic segment requires both tangents explicitly, and a cubic
   terminal key is invalid. Keys are strictly increasing at finite time >= 0.
   Positions are [-8,8], sizes [0,8], degrees [-1e6,1e6], scales [-16,16],
   opacity/RGB [0,1]. Cubic overshoot is clamped to the property bounds.
   Sampling clamps to endpoints; a positive trackLoop wraps age before lookup.
   Age is now - max(own start, manual show, parent shown), clamped at zero.
   The fixed page pool preserves value-copy ownership. */
enum { PMOSMaxTrackKeys = 8192, PMOSMaxPageTrackKeys = 32768 };
typedef enum {
    PMOSTrackX, PMOSTrackY, PMOSTrackW, PMOSTrackH,
    PMOSTrackRotation, PMOSTrackScaleX, PMOSTrackScaleY,
    PMOSTrackOpacity, PMOSTrackRed, PMOSTrackGreen, PMOSTrackBlue,
    PMOSTrackPropertyCount
} PMOSTrackProperty;
typedef enum { PMOSTrackLinear, PMOSTrackStep, PMOSTrackCubic } PMOSTrackEase;
typedef struct {
    double time, value, inTangent, outTangent;
    PMOSTrackEase ease;
} PMOSTrackKey;
typedef struct { int offset, count; } PMOSTrack;
enum { PMOSBlendNormal = 0, PMOSBlendAdd = 1 };
enum { PMOSHasScaleX = 1, PMOSHasScaleY = 2, PMOSHasOpacity = 4, PMOSHasColor = 8 };
typedef struct {double x,y,w,h,start,duration,fade;int kind,parent,depth,cover,open,screen,dest,fill,loop,handler,hidden;unsigned rgba;char id[64],src[256],label[256],to[64];int challenge; char dropTarget[64]; int dropIndex, alphaHit;
    PMOSMotion motion;
    char tapFace[64]; /* Optional descendant ID. Empty flashes the whole node. */
    int tapFaceIndex;
    int songSuppressed; /* Permanent for this declaration, including inherited suppression. */
    /* Clockwise screen degrees; scales permit flips/zero. Flags distinguish
       explicit zero from legacy aggregate-zero defaults (scale/opacity = 1). */
    double rotation, scaleX, scaleY, opacity, trackLoop;
    unsigned numericFlags;
    int blend; /* Image only: normal(default) or source-alpha additive. */
    PMOSTrack tracks[PMOSTrackPropertyCount];
} PMOSNode;
enum { PMOSProgressKeyMax = 64, PMOSProgressAccessLimit = 128 };
/* Page audio is declarative: preparing a page must never start playback.
   Page cues use the active page clock; tap cues run only after accepted input.
   Two exclusive channels prevent accidental BGM/effect overlap within a channel. */
enum { PMOSMaxAudioCues = 64 };
typedef enum { PMOSAudioPage, PMOSAudioTap } PMOSAudioEvent;
typedef enum { PMOSAudioBGM, PMOSAudioEffect } PMOSAudioChannel;
typedef struct {
    int screen, loop;
    PMOSAudioEvent event;
    PMOSAudioChannel channel;
    double start, duration, volume;
    char src[256], introSrc[256], target[64];
} PMOSAudioCue;
enum { PMOSMaxChallenges = 32, PMOSMaxChallengeTiers = 16,
       PMOSChallengeIdMax = PMOSProgressKeyMax - (sizeof("door..clear") - 1) };
typedef enum { PMOSChallengeLocked, PMOSChallengeClosed, PMOSChallengeClear } PMOSChallengeState;
typedef struct {
    int after;
    float hp, perfect, good, bad, miss;
} PMOSChallengeTier;
/* Lua challenge.cues is optional. Supply a dense 1-based array of dictionaries.
   at >= 0, duration > 0 and their sum must be finite gameplay seconds. Each cue
   needs text, src or blockPause=true. Strings are 1..255 bytes without NUL.
   src is a local PNG/JPG/JPEG/WebP filename. Omitted strings are empty and
   blockPause defaults to false. The page accepts up to 128 cues total, in
   declaration and array order. Exceeding that limit rejects the page. */
enum { PMOSMaxChallengeCues = 128 };
typedef struct {
    double at, duration; /* Seconds on the gameplay clock. */
    char text[256], src[256];
    int blockPause;
} PMOSChallengeCue;
/* Planned per-song presentation, independent of challenges/HP. song is a
   one-based chapter-order index. Empty/omitted difficulty is resolved by the
   host to the exact installed chart slot, never a wildcard. Duplicate
   (song, difficulty) declarations are invalid. Strings are bounded UTF-8 bytes
   without NUL; title/message/button/src are nonempty. src is a local still
   PNG/JPG/JPEG/WebP basename; the host must enforce filesystem/symlink safety. */
enum { PMOSMaxSongInterruptions = 16, PMOSSongInterruptionMaxDelay = 600 };
typedef enum { PMOSSongInterruptionQuit = 1 } PMOSSongInterruptionAction;
typedef struct {
    int song;
    char difficulty[96];
    double at, delay; /* Finite at >= 0; delay in [0,600], default 2 seconds. */
    int staged; /* Explicit stage duration opts in; legacy delay keeps old timing. */
    double effectDuration, blackDuration, blueDuration, audioVolume;
    double effectAudioDelay, blackAudioDelay, blueAudioDelay;
    int audioTail;
    int completeChallenge; /* Opt-in: verified terminal presentation completes the bound trial. */
    char effectAudioSrc[256], blackAudioSrc[256], blueAudioSrc[256];
    char src[256], title[256], message[1024], button[256];
    PMOSSongInterruptionAction action; /* Required explicit Lua action='quit'. */
} PMOSSongInterruption;
/* Per-song native display overrides, independent of challenges/interruption.
   song is a one-based chapter index; omitted/empty difficulty is an exact host
   default-chart selection, NOT a wildcard. No declaration means no override.
   Presence flags distinguish omitted fields, explicit normal, false and empty
   custom text. All strings are owned UTF-8 bytes without embedded NUL.
   cover is a local PNG basename (host still enforces filesystem/symlink safety).
   Text tables require mode; all other fields are optional. normal means the
   actual native value, never another field/song or a synthesized replacement.
   interval defaults to .08 seconds; supplied values must be finite in (0,600].
   The host interprets text/characters only for the selected mode. */
enum { PMOSMaxSongPresentations = 32, PMOSPresentationMaxInterval = 600 };
typedef enum {
    PMOSPresentationNormal, PMOSPresentationCustom, PMOSPresentationScramble,
    PMOSPresentationHidden, PMOSPresentationQuestion
} PMOSPresentationMode;
typedef struct {
    PMOSPresentationMode mode;
    char text[256], characters[1024];
    double interval;
    int hasText, hasCharacters, hasInterval;
} PMOSPresentationText;
/* Independent gameplay Text policy. Missing fields/normal are a complete bypass.
   Only normal/hidden/scramble/question are accepted; text/custom are not.
   characters/interval are allowed only with scramble; question displays "?". */
typedef struct {
    PMOSPresentationText title, difficulty;
    int hasTitle, hasDifficulty;
} PMOSGameplayPresentation;
typedef enum { PMOSPresentationNative, PMOSPresentationBlack } PMOSPresentationStyle;
typedef enum { PMOSPresentationBefore, PMOSPresentationCovered } PMOSPresentationLoad;
typedef struct {
    PMOSPresentationStyle style;
    PMOSPresentationLoad load;
    int waitReady;
    int hasStyle, hasLoad, hasWaitReady;
} PMOSPresentationTransition;
/* Omitted style is native. Native accepts only before/false (the native path
   itself owns its readiness); black defaults to covered/true. Explicit native
   conflicts are errors, not silent rewrites. hasTransition gates use of this
   entire plan, so a missing transition preserves the existing native path. */
typedef struct {
    int song;
    char difficulty[96], cover[256];
    PMOSPresentationText title, composer, charter;
    char difficultyText[256];
    int showAT;
    PMOSPresentationTransition transition;
    PMOSGameplayPresentation gameplay;
    int hasDifficulty, hasCover, hasTitle, hasComposer, hasCharter;
    int hasDifficultyText, hasShowAT, hasTransition, hasGameplay;
} PMOSSongPresentation;
enum { PMOSMaxChallengeIntro = 4, PMOSMaxChallengeNextSongs = 2, PMOSMaxChallengeReplays = 8 };
typedef struct { int song; char difficulty[96]; } PMOSChallengeSong;
typedef struct {
    char id[PMOSChallengeIdMax + 1], difficulty[96]; /* Empty difficulty if omitted. */
    int song, failures, tierCount;
    PMOSChallengeState state;
    PMOSChallengeTier tiers[PMOSMaxChallengeTiers]; /* Increasing after, starting at zero. */
    int courseCount, lifeTier; /* 3 visible songs, optional fourth; -1 follows the current chapter-local tier. */
    PMOSChallengeSong course[4];
    unsigned lockedSlotMask; /* Optional detail icons; never chart permissions. */
    int countAttempts, normalDetail, optionCount, timedHP, ignoreSongEffects;
    PMOSChallengeSong options[PMOSMaxChallengeReplays], playAs;
    double phaseAt;
    PMOSChallengeTier phase;
    char coveredMovie[256]; int coveredMovieSkippable; /* opt-in; defaults to zero */
    int noPause, preview, replayCount;
    PMOSChallengeSong replaySongs[PMOSMaxChallengeReplays];
    int cueStart, cueCount;
    int introCount, introSkippable, introOnReplay, showDetail, nextSongCount; /* showDetail defaults to 1. Zero starts play after intro. */
    char intro[PMOSMaxChallengeIntro][256]; /* Local GIF/MP4 basenames in playback order. */
    PMOSChallengeSong nextSongs[PMOSMaxChallengeNextSongs]; /* After each clear, in order. */
    int songSuppressed;
} PMOSChallenge;
enum { PMOSMaxUnlockAnimations = 32,
       PMOSUnlockIdMax = PMOSProgressKeyMax - (sizeof("unlock.") - 1) };
typedef enum { PMOSUnlockMod, PMOSUnlockC5, PMOSUnlockC6, PMOSUnlockC7,
               PMOSUnlockC8, PMOSUnlockC9 } PMOSUnlockStyle;
typedef enum { PMOSUnlockEnter, PMOSUnlockEvent } PMOSUnlockWhen;
/* unlockAnimation{...} requires a unique progress-safe id, a one-based song and
   a style. src is a UTF-8 local MP4/PMA basename or a known @stock clip, required
   for mod. All supplied times are seconds in [0,86400]. after delays playback.
   Each omitted info bound is -1 so the presenter resolves the clip/style default.
   A supplied bound has its presence flag set, including an explicit zero.
   When both are supplied, infoUntil must follow infoAt. An explicit duration
   must be positive and contain the supplied bounds (infoAt < duration). */
typedef struct {
    char id[PMOSUnlockIdMax + 1], progressKey[PMOSProgressKeyMax + 1], src[256];
    int song, once, seen;
    PMOSUnlockStyle style;
    PMOSUnlockWhen when;
    double after, infoAt, infoUntil, duration; /* 0 duration = automatic. */
    int hasInfoAt, hasInfoUntil;
} PMOSUnlockAnimation;
/* Optional once-only native map scene. The host presents sourceScreen without
   input, runs its clock for duration, then completes key and displays toScreen.
   The VM only reads progress; it never schedules playback or marks completion.
   initialScreen selects sourceScreen while unseen, otherwise toScreen. This
   plan does not change PMOSPage.initialScreen or reserve an ordinary screen. */
enum { PMOSEnterSceneKeyMax = PMOSProgressKeyMax - (sizeof("scene.") - 1),
       PMOSEnterSceneMaxSeconds = 600 };
typedef struct {
    int declared;
    char key[PMOSProgressKeyMax + 1]; /* Full scene.<key>; authored key: 1..58 ASCII bytes. */
    char sourceScreenName[PMOSScreenNameSize], toName[PMOSScreenNameSize];
    int sourceScreen, toScreen, initialScreen; /* Resolved zero-based indices; -1 when absent. */
    double duration; /* Required finite seconds in (0,600]. */
    int seen; /* Load-time progress snapshot; any nonzero value means complete. */
    int once; /* Default true. False is a per-visit scene with no save reads/writes. */
    int edition; /* Increasing completion value, default 1. */
    PMOSChallengeSong startSong;
    char banner[256];
    double bannerAt, bannerDuration;
    int previewTrack;
} PMOSEnterScene;
/* Entry transitions are immutable declarations, not runtime Lua callbacks.
   Lua loops/functions may generate ordinary frame/image declarations up front.
   Only the host samples the timeline; no per-frame Lua is exposed. */
typedef enum {
    PMOSEntryTransitionNative, PMOSEntryTransitionVideo, PMOSEntryTransitionTimeline
} PMOSEntryTransitionKind;
typedef enum { PMOSEntryLoadCovered, PMOSEntryLoadEnd, PMOSEntryLoadTime } PMOSEntryLoad;
typedef enum { PMOSEntryRevealNative, PMOSEntryRevealNone } PMOSEntryReveal;
/* Transition-only safety ceiling; ordinary map/node clocks are unchanged. */
enum { PMOSEntryTransitionMaxSeconds = 600 };
typedef struct {
    int declared;
    PMOSEntryTransitionKind kind;
    PMOSEntryLoad load;
    PMOSEntryReveal reveal; /* Custom only: native CutIn (default), or no extra reveal. */
    char src[256], sequence[256], screenName[PMOSScreenNameSize];
    int screen; /* Reserved page screen index for timeline, otherwise -1. */
    double duration, at; /* Explicit duration: (0,600]; at: [0,600].
                            Absent video duration means intrinsic end; host must
                            reject/fallback for overlong media, never silently clamp. */
    int hasDuration, hasAt; /* Preserve an explicit at=0. */
    int exitToChapter; /* Explicit map Back may reuse this PMA; default off. */
} PMOSEntryTransition;
/* Native accepts only covered; authored transitions default to end. Native
   covered is a host signal. Authored covered requires at as an author-declared
   coverage marker, not measured opacity. time always requires at. Loading and
   revealing a ready scene are distinct host operations. Timeline requires a
   positive duration; native timing cannot be overridden. Native allows only
   kind/load fields. Custom reveal=none leaves the authored reveal to the host
   instead of requesting an additional native CutIn after readiness. */
typedef struct {int nodes,screens;double aspect;char names[PMOSMaxScreens][PMOSScreenNameSize];PMOSNode elements[PMOSMaxNodes];int listFirst,count,listSwitchHidden,selectedLifeTier; int nativeChapter; /* 8 or 9, defaults to 9. */ PMOSCard cards[128];char error[384];
    int cueCount; PMOSChallengeCue cues[PMOSMaxChallengeCues];
    int challengeCount; PMOSChallenge challenges[PMOSMaxChallenges];
    /* onEnterMovie accepts local .mp4 or .pma sequence basenames. */
    char entryMovieKey[65],entryMovieName[256]; int entryMovieSeen, entryMovieNoSkip; /* opt-in per entry; zero retains Skip */
    char chapterCover[256]; /* Last chapterCover(stillBasename) during declaration; empty = configured art. */
    int nativePhase; /* 1 by default, or 2 for nativeChapter(9, 2). */
    /* Scan in declaration order for when == PMOSUnlockEnter && !seen. seen is
       a load-time snapshot of once && progress.get(progressKey) != 0. */
    int unlockAnimationCount;
    PMOSUnlockAnimation unlockAnimations[PMOSMaxUnlockAnimations];
    PMOSEntryTransition entryTransition;
    /* First non-transition screen, or -1 if none (host may use its card sheet).
       elements/names retain their original declaration indices. */
    int initialScreen;
    int trackKeyCount;
    PMOSTrackKey trackKeys[PMOSMaxPageTrackKeys];
    int songInterruptionCount;
    PMOSSongInterruption songInterruptions[PMOSMaxSongInterruptions];
    PMOSEnterScene enterScene;
    int audioCueCount;
    PMOSAudioCue audioCues[PMOSMaxAudioCues];
    int songPresentationCount;
    PMOSSongPresentation songPresentations[PMOSMaxSongPresentations];
} PMOSPage;
typedef struct PMOSSession PMOSSession;
typedef struct {int song, dest, element, visible; char error[384]; int checkpoint; char difficulty[96]; int challenge;
    /* A nonempty revealTitle tags a focus/popup. element is its resolved local
       target and song is the optional one-based native song (0 to resume only). */
    char revealTitle[256], revealText[1024];
    int listSwitchHidden,selectedLifeTier;
    /* One-based page index for an event scene. 0 also represents a suppressed
       once event. Each click reads live/staged progress. The presenter writes
       unlock.<id> = 1 on completion for once scenes. The VM never marks them. */
    int unlockAnimation;
} PMOSAction;

typedef struct { char key[PMOSProgressKeyMax + 1]; int value; } PMOSProgressChange;
typedef struct {
    void *context;
    int (*read)(void *context, const char *key, int *value);
    int (*commit)(void *context, const PMOSProgressChange *changes, size_t count);
} PMOSProgress;

/* Each load/click allows up to PMOSProgressAccessLimit combined gets/sets.
   Keys are 1..64 ASCII bytes from [A-Za-z0-9_.-]. Values are Lua integers
   representable as C int. Reads see staged writes. Repeated sets coalesce.
   read returns 1 on success (value = 0 for a missing key). If read is NULL,
   unstaged keys read as zero. set requires a commit callback.
   After validation, commit receives one nonempty batch. It must atomically
   apply all changes and return 1, or leave storage unchanged and return 0.
   Only stored progress is transactional. Lua closure state survives failed clicks.
   Callbacks are synchronous. Their key/batch arguments are borrowed for the call.
   Keep context valid until stop and do not reenter the session from callbacks. */
/* Evaluate a declaration in isolation. Reads see staged writes, but the caller's
   commit callback is never invoked. An absent/invalid cover yields an empty name. */
int PMOSPreviewCover(const char *source, size_t len, int songs, PMOSProgress progress, char name[256]);
PMOSSession *PMOSStartWithProgress(const char *source, size_t len, int songs,
                                  PMOSPage *page, PMOSProgress callbacks);

/* The caller owns the source and page and may release both after start returns.
   Serialize clicks and stop for a given session. A failed start sets page->error. */
PMOSSession *PMOSStart(const char *source, size_t len, int songs, PMOSPage *page);
void PMOSStop(PMOSSession *session);
/* Lua songVisible(song, bool) is declaration-only. Songs start visible and the
   last declaration wins. This query returns false for invalid one-based indices. */
int PMOSSongVisible(const PMOSSession *session, int song);
/* Pass the zero-based element index (handler flags a Lua callback or a playable
   static challenge, both dispatched via PMOSClick). Static actions
   are supported too. song defaults to 0, dest and element to -1. For show/hide,
   element indexes page->elements on the clicked screen and visible is 1/0.
   checkpoint is 0 for ordinary actions, 1 for session, or 2 for relaunch.
   Checkpoints use dest for a page or song with an optional difficulty (empty if omitted).
   challenge is a 1-based index into page->challenges, or 0 when absent. A locked
   challenge returns a successful empty action. Cleared challenges can be replayed.
   Failure returns 0, clears the action and sets out->error. */
int PMOSClick(PMOSSession *session, int zeroBasedNode, PMOSAction *out);
int PMBuildOSPage(const char *source,size_t len,int songs,PMOSPage *page);
#ifdef __cplusplus
}
#endif
