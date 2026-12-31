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

static void emit(NSDictionary *info, NSString *bundleID, NSString *parentID) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    NSString *title = info[@"kMRMediaRemoteNowPlayingInfoTitle"] ?: @"";
    out[@"title"] = title;
    out[@"artist"] = info[@"kMRMediaRemoteNowPlayingInfoArtist"] ?: @"";
    out[@"album"] = info[@"kMRMediaRemoteNowPlayingInfoAlbum"] ?: @"";
    out[@"duration"] = info[@"kMRMediaRemoteNowPlayingInfoDuration"] ?: @0;
    double rate = [info[@"kMRMediaRemoteNowPlayingInfoPlaybackRate"] doubleValue];
    out[@"playing"] = @(rate > 0);
    double elapsed = [info[@"kMRMediaRemoteNowPlayingInfoElapsedTime"] doubleValue];
    NSDate *stamp = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
    if ([stamp isKindOfClass:NSDate.class] && rate > 0) elapsed += -stamp.timeIntervalSinceNow * rate;
    out[@"elapsed"] = @(elapsed);
    out[@"bundle"] = bundleID ?: @"";
    out[@"parent"] = parentID ?: @"";
    // A line only when something besides the clock changed (the cover can
    // arrive a moment after the title). Each line carries the cover, so Nook
    // can pick it up whenever it starts listening to a player.
    NSString *identity = [NSString stringWithFormat:@"%@|%@|%@|%@", out[@"bundle"], title, out[@"artist"], out[@"album"]];
    NSData *art = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
    if (art.length) out[@"artwork"] = [art base64EncodedStringWithOptions:0];
    NSString *line = [NSString stringWithFormat:@"%@|%@|%@|%lu", identity, out[@"playing"], out[@"duration"], (unsigned long)art.length];
    if ([line isEqualToString:lastLine]) return;
    lastLine = line;
    NSData *json = [NSJSONSerialization dataWithJSONObject:out options:0 error:nil];
    if (!json) return;
    fwrite(json.bytes, 1, json.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

static void poll(void) {
    GetInfoFn getInfo = fn(@"MRMediaRemoteGetNowPlayingInfo");
    GetClientFn getClient = fn(@"MRMediaRemoteGetNowPlayingClient");
    ClientBundleFn bundleOf = fn(@"MRNowPlayingClientGetBundleIdentifier");
    ClientBundleFn parentOf = fn(@"MRNowPlayingClientGetParentAppBundleIdentifier");
    if (!getInfo) return;
    void (^withClient)(NSString *, NSString *) = ^(NSString *bundleID, NSString *parentID) {
        getInfo(queue, ^(NSDictionary *info) { emit(info ?: @{}, bundleID, parentID); });
    };
    if (getClient && bundleOf) {
        getClient(queue, ^(id client) {
            NSString *b = client ? (__bridge NSString *)bundleOf(client) : nil;
            NSString *p = client && parentOf ? (__bridge NSString *)parentOf(client) : nil;
            withClient(b, p);
        });
    } else {
        withClient(nil, nil);
    }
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

// One command from NOOK_NP_COMMAND: toggle, next, previous, or seek:<seconds>.
void nook_send(void) {
    const char *raw = getenv("NOOK_NP_COMMAND");
    NSString *cmd = raw ? @(raw) : @"";
    if ([cmd hasPrefix:@"seek:"]) {
        SetElapsedFn set = fn(@"MRMediaRemoteSetElapsedTime");
        if (set) set([[cmd substringFromIndex:5] doubleValue]);
    } else {
        SendFn send = fn(@"MRMediaRemoteSendCommand");
        int code = [cmd isEqualToString:@"next"] ? 4 : [cmd isEqualToString:@"previous"] ? 5 : 2;
        if (send) send(code, nil);
    }
    // The command is delivered asynchronously: stay alive until it is out.
    [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.5]];
}
