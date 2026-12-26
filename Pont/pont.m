// Lit « À l'écoute » (Musique, Spotify, YouTube dans un navigateur…) et pilote la lecture.
//
// Depuis macOS 15.4, MediaRemote ne répond qu'aux programmes d'Apple. Cette bibliothèque est donc
// chargée par /usr/bin/perl, qui en fait partie. C'est une API privée : si une version de macOS
// la ferme, Îlot revient aux annonces de Musique et de Spotify.
//
// Sortie : une ligne JSON par changement. Entrée : toggle, next, previous, seek <secondes>.
#import <Foundation/Foundation.h>
#import <dlfcn.h>

static void *remote;
static NSData *lastArt;
static NSInteger artId;
static BOOL pending;

static void *symbol(const char *name) { return remote ? dlsym(remote, name) : NULL; }

static void emit(NSDictionary *line) {
    NSData *json = [NSJSONSerialization dataWithJSONObject:line options:0 error:nil];
    if (!json) return;
    fwrite(json.bytes, 1, json.length, stdout);
    fputc('\n', stdout);
    fflush(stdout);
}

static NSString *text(NSDictionary *info, NSString *key) {
    id value = info[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:key]];
    return [value isKindOfClass:NSString.class] ? value : @"";
}

static double number(NSDictionary *info, NSString *key) {
    id value = info[[@"kMRMediaRemoteNowPlayingInfo" stringByAppendingString:key]];
    double result = [value isKindOfClass:NSNumber.class] ? [value doubleValue] : 0;
    return isfinite(result) ? result : 0;
}

static void publish(NSString *bundle, NSDictionary *info) {
    NSMutableDictionary *line = [@{
        @"title": text(info, @"Title"), @"artist": text(info, @"Artist"), @"bundle": bundle ?: @"",
        @"duration": @(number(info, @"Duration")), @"elapsed": @(number(info, @"ElapsedTime")),
        @"rate": @(number(info, @"PlaybackRate")),
    } mutableCopy];
    id stamp = info[@"kMRMediaRemoteNowPlayingInfoTimestamp"];
    line[@"stamp"] = @([stamp isKindOfClass:NSDate.class] ? [stamp timeIntervalSince1970]
                                                          : NSDate.date.timeIntervalSince1970);
    id art = info[@"kMRMediaRemoteNowPlayingInfoArtworkData"];
    if (![art isKindOfClass:NSData.class]) art = nil;
    if (art && ![art isEqual:lastArt]) {
        artId++;
        line[@"art"] = [art base64EncodedStringWithOptions:0];
    }
    lastArt = art;
    line[@"artId"] = @(art ? artId : 0);
    emit(line);
}

static void refresh(void) {
    pending = NO;
    void (*getInfo)(dispatch_queue_t, void (^)(NSDictionary *)) = symbol("MRMediaRemoteGetNowPlayingInfo");
    void (*getClient)(dispatch_queue_t, void (^)(id)) = symbol("MRMediaRemoteGetNowPlayingClient");
    NSString *(*getBundle)(id) = symbol("MRNowPlayingClientGetBundleIdentifier");
    NSString *(*getParent)(id) = symbol("MRNowPlayingClientGetParentAppBundleIdentifier");
    if (!getInfo) return;
    void (^read)(NSString *) = ^(NSString *bundle) {
        getInfo(dispatch_get_main_queue(), ^(NSDictionary *info) { publish(bundle, info ?: @{}); });
    };
    if (!getClient) return read(nil);
    getClient(dispatch_get_main_queue(), ^(id client) {
        NSString *bundle = client && getParent ? getParent(client) : nil;
        if (!bundle && client && getBundle) bundle = getBundle(client);
        read([bundle copy]);
    });
}

// Un changement de piste envoie plusieurs annonces d'affilée : une seule lecture suffit.
static void changed(void) {
    if (pending) return;
    pending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 100 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ refresh(); });
}

static void obey(NSString *order) {
    BOOL (*send)(int, NSDictionary *) = symbol("MRMediaRemoteSendCommand");
    void (*seek)(double) = symbol("MRMediaRemoteSetElapsedTime");
    NSDictionary *codes = @{@"toggle": @2, @"next": @4, @"previous": @5};
    if (codes[order] && send) send([codes[order] intValue], nil);
    if ([order hasPrefix:@"seek "] && seek) seek([order substringFromIndex:5].doubleValue);
    changed();
}

__attribute__((visibility("default"))) void ilot_pont(void) {
    @autoreleasepool {
        remote = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_NOW);
        void (*listen)(dispatch_queue_t) = symbol("MRMediaRemoteRegisterForNowPlayingNotifications");
        if (!listen) exit(1);
        listen(dispatch_get_main_queue());
        for (NSString *name in @[@"kMRMediaRemoteNowPlayingInfoDidChangeNotification",
                                 @"kMRMediaRemoteNowPlayingApplicationDidChangeNotification",
                                 @"kMRMediaRemoteNowPlayingApplicationIsPlayingDidChangeNotification"]) {
            [NSNotificationCenter.defaultCenter addObserverForName:name object:nil queue:NSOperationQueue.mainQueue
                                                        usingBlock:^(NSNotification *note) { changed(); }];
        }
        static NSMutableString *buffer;
        buffer = [NSMutableString string];
        static dispatch_source_t input;
        input = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, 0, 0, dispatch_get_main_queue());
        dispatch_source_set_event_handler(input, ^{
            char bytes[256];
            ssize_t count = read(0, bytes, sizeof bytes);
            if (count <= 0) exit(0); // Îlot est fermé.
            [buffer appendString:[[NSString alloc] initWithBytes:bytes length:count encoding:NSUTF8StringEncoding] ?: @""];
            NSArray *lines = [buffer componentsSeparatedByString:@"\n"];
            [buffer setString:lines.lastObject];
            for (NSUInteger i = 0; i + 1 < lines.count; i++) obey(lines[i]);
        });
        dispatch_resume(input);
        refresh();
    }
    CFRunLoopRun();
}
