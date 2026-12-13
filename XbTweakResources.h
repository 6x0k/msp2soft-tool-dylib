//
//  XbTweakResources.h
//  6x0k Space — embedded copies of app.js / boot.js / stub.js / seed.js /
//  bridge.js / xbhook.js / d1.json / d2.json / d3.json.
//
//  The resources are generated into XbTweakResources.m at build time
//  (tools/gen-embedded.py). They are used when the dylib is injected into an
//  app without any accompanying files — e.g. Sideloadly, ESign, TrollStore or
//  TrollFools — and as a fallback when the sandbox blocks the shared path.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Decompressed contents of an embedded resource, or nil when the name is
/// unknown. Lookup is case-insensitive ("app.js" == "APP.JS").
FOUNDATION_EXPORT NSData * _Nullable XbEmbeddedDataForResource(NSString *filename);

NS_ASSUME_NONNULL_END
