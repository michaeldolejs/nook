// Reads the system's Now Playing information (any player: browsers, Tidal,
// SoundCloud…) and sends it playback commands. macOS only lets Apple-signed
// processes use the private MediaRemote framework, so this library is loaded
// into /usr/bin/perl by nowplaying.pl and prints JSON lines for Nook.
// The approach follows ungive/mediaremote-adapter (BSD-3-Clause).
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>

typedef void (*GetInfoFn)(dispatch_queue_t, void (^)(NSDictionary *));
typedef void (*GetClientFn)(dispatch_queue_t, void (^)(id));
typedef CFStringRef (*ClientBundleFn)(id);
typedef void (*RegisterFn)(dispatch_queue_t);
typedef bool (*SendFn)(int, id);
typedef void (*SetElapsedFn)(double);

static CFBundleRef bundle(void) {
    static CFBundleRef b;
    if (!b) b = CFBundleCreate(NULL, (__bridge CFURLRef)[NSURL fileURLWithPath:
        @"/System/Library/PrivateFrameworks/MediaRemote.framework"]);
    return b;
}
static void *fn(NSString *name) { return CFBundleGetFunctionPointerForName(bundle(), (__bridge CFStringRef)name); }

static dispatch_queue_t queue;
static NSString *lastLine = @"";

typedef void (*ClientsFn)(dispatch_queue_t, void (^)(NSArray *));
typedef id (*OriginFn)(void);
typedef CFTypeRef (*PathFn)(id, id, id);
typedef void (*PlayerInfoFn)(CFTypeRef, bool, dispatch_queue_t, void (^)(NSDictionary *, id));
typedef void (*PlayerStateFn)(CFTypeRef, dispatch_queue_t, void (^)(unsigned));
typedef void (*SendToPlayerFn)(unsigned, NSDictionary *, CFTypeRef, unsigned, dispatch_queue_t, void (^)(unsigned, id));

static NSDictionary *describe(NSDictionary *info, NSString *bundleID, NSString *parentID, bool playing) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    out[@"title"] = info[@"kMRMediaRemoteNowPlayingInfoTitle"] ?: @"";
    out[@"artist"] = info[@"kMRMediaRemoteNowPlayingInfoArtist"] ?: @"";
    out[@"album"] = info[@"kMRMediaRemoteNowPlayingInfoAlbum"] ?: @"";
    out[@"duration"] = info[@"kMRMediaRemoteNowPlayingInfoDuration"] ?: @0;
    double rate = [info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] doubleValue];
    double elapsed = [info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"] doubleValue];
    NSDate *stamp = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
    if ([stamp isKindOfClass:NSDate.class] && rate > 0) elapsed += -stamp.timeIntervalSinceNow * rate;
    out[@"elapsed"] = @(elapsed);
    out[@"playing"] = @(playing);
    out[@"bundle"] = bundleID ?: @"";
    out[@"parent"] = parentID ?: @"";
    NSData *art = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
    if (art.length) out[@"artwork"] = [art base64EncodedStringWithOptions:0];
    out[@"artworkSize"] = @(art.length);
    return out;
}

// Every player macOS knows of, with what it plays, as one JSON line:
// {"players": [...]}. A line only when something besides the clock changed;
// each carries the covers, so Nook can pick them up whenever it starts.
static void poll(void) {
    ClientsFn clients = fn(@"MRMediaRemoteGetNowPlayingClients");
    ClientBundleFn bundleOf = fn(@"MRNowPlayingClientGetBundleIdentifier");
    ClientBundleFn parentOf = fn(@"MRNowPlayingClientGetParentAppBundleIdentifier");
    OriginFn origin = fn(@"MRMediaRemoteGetLocalOrigin");
    PathFn makePath = fn(@"MRNowPlayingPlayerPathCreate");
    PlayerInfoFn infoOf = fn(@"MRMediaRemoteGetNowPlayingInfoForPlayer");
    PlayerStateFn stateOf = fn(@"MRMediaRemoteGetPlaybackStateForPlayer");
    if (!clients || !bundleOf || !origin || !makePath || !infoOf || !stateOf) return;
    clients(queue, ^(NSArray *list) {
        NSMutableArray *players = [NSMutableArray array];
        dispatch_group_t group = dispatch_group_create();
        for (id client in list) {
            NSString *b = (__bridge NSString *)bundleOf(client);
            NSString *p = parentOf ? (__bridge NSString *)parentOf(client) : nil;
            CFTypeRef path = makePath(origin(), client, nil);
            if (!path) continue;
            __block unsigned state = 0;
            __block NSDictionary *info = nil;
            dispatch_group_enter(group);
            stateOf(path, queue, ^(unsigned s) { state = s; dispatch_group_leave(group); });
            dispatch_group_enter(group);
            infoOf(path, true, queue, ^(NSDictionary *d, id artwork) { info = d; dispatch_group_leave(group); });
            dispatch_group_notify(group, queue, ^{
                // 1 is playing; a player with nothing loaded is left out.
                NSDictionary *d = describe(info ?: @{}, b, p, state == 1);
                @synchronized (players) { if ([d[@"title"] length]) [players addObject:d]; }
            });
        }
        dispatch_group_notify(group, queue, ^{
            NSMutableString *key = [NSMutableString string];
            for (NSDictionary *d in players)
                [key appendFormat:@"%@|%@|%@|%@|%@|%@;", d[@"bundle"], d[@"title"], d[@"artist"], d[@"playing"], d[@"duration"], d[@"artworkSize"]];
            if ([key isEqualToString:lastLine]) return;
            lastLine = key;
            NSData *json = [NSJSONSerialization dataWithJSONObject:@{@"players": players} options:0 error:nil];
            if (!json) return;
            fwrite(json.bytes, 1, json.length, stdout);
            fputc('\n', stdout);
            fflush(stdout);
        });
    });
}

// Streams changes as JSON lines until Nook closes the pipe.
void nook_stream(void) {
    queue = dispatch_queue_create("nook.nowplaying", DISPATCH_QUEUE_SERIAL);
    RegisterFn reg = fn(@"MRMediaRemoteRegisterForNowPlayingNotifications");
    if (reg) reg(queue);
    for (NSString *name in @[@"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                             @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification",
                             @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification"]) {
        [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:nil
                                                    usingBlock:^(NSNotification *n) { poll(); }];
    }
    // A slow poll as well, in case a player does not announce a change.
    dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC, NSEC_PER_SEC / 4);
    dispatch_source_set_event_handler(timer, ^{
        // Nook gone: stop.
        if (getppid() == 1) exit(0);
        poll();
    });
    dispatch_resume(timer);
    CFRunLoopRun();
}

// One command from NOOK_NP_COMMAND: toggle, play, pause, next, previous or
// seek:<seconds>; to one player when NOOK_NP_TARGET names its bundle identifier.
void nook_send(void) {
    const char *raw = getenv("NOOK_NP_COMMAND");
    NSString *cmd = raw ? @(raw) : @"";
    if ([cmd hasPrefix:@"seek:"]) {
        SetElapsedFn set = fn(@"MRMediaRemoteSetElapsedTime");
        if (set) set([[cmd substringFromIndex:5] doubleValue]);
    } else {
        int code = [cmd isEqualToString:@"next"] ? 4 : [cmd isEqualToString:@"previous"] ? 5
                 : [cmd isEqualToString:@"pause"] ? 1 : [cmd isEqualToString:@"play"] ? 0 : 2;
        const char *target = getenv("NOOK_NP_TARGET");
        if (target && *target) {
            // One player only, by its bundle identifier.
            ClientsFn clients = fn(@"MRMediaRemoteGetNowPlayingClients");
            ClientBundleFn bundleOf = fn(@"MRNowPlayingClientGetBundleIdentifier");
            OriginFn origin = fn(@"MRMediaRemoteGetLocalOrigin");
            PathFn makePath = fn(@"MRNowPlayingPlayerPathCreate");
            SendToPlayerFn sendTo = fn(@"MRMediaRemoteSendCommandToPlayer");
            NSString *wanted = @(target);
            dispatch_queue_t q = dispatch_queue_create("nook.nowplaying.send", DISPATCH_QUEUE_SERIAL);
            if (clients && bundleOf && origin && makePath && sendTo) clients(q, ^(NSArray *list) {
                for (id client in list) {
                    if (![(__bridge NSString *)bundleOf(client) isEqualToString:wanted]) continue;
                    CFTypeRef path = makePath(origin(), client, nil);
                    if (path) sendTo(code, nil, path, 0, q, ^(unsigned error, id statuses) {});
                }
            });
        } else {
            SendFn send = fn(@"MRMediaRemoteSendCommand");
            if (send) send(code, nil);
        }
    }
    // The command is delivered asynchronously: stay alive until it is out.
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.8]];
}
