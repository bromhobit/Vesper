// SPDX-License-Identifier: MIT
// VESPER — Safe External Handoff Launcher for FirefoxD (Gecko 164.0a1)
// Verified bundle IDs:
//   - Primary Build 13: org.firefoxd.ios.gecko
//   - Legacy pre-13:    org.neonbrowser.ios.gecko
// Verified URL schemes:
//   - firefoxd://open-url?url=<percent-encoded-http(s)-url>
//   - firefox://open-url?url=<percent-encoded-http(s)-url>
// NEVER forwards cookies/auth/session tokens. NEVER auto-launches Safari!

#ifndef VESPER_FIREFOXD_LAUNCHER_H
#define VESPER_FIREFOXD_LAUNCHER_H

#import <Foundation/Foundation.h>
#import "VesperWebKitShieldBridge.h"

NS_ASSUME_NONNULL_BEGIN

extern NSString *const VesperFirefoxDBundleID;
extern NSString *const VesperFirefoxDLegacyBundleID;
extern NSString *const VesperFirefoxDPrimaryScheme;
extern NSString *const VesperFirefoxDAliasScheme;

typedef NS_ENUM(NSInteger, VesperFirefoxDLaunchStatus) {
    VesperFirefoxDLaunchStatusOpened = 0,
    VesperFirefoxDLaunchStatusCopiedFallback = 1,
    VesperFirefoxDLaunchStatusUnavailableNoSafariFallback = 2,
    VesperFirefoxDLaunchStatusDeniedPolicy = 3,
    VesperFirefoxDLaunchStatusDeniedUserCancelled = 4,
    VesperFirefoxDLaunchStatusDeniedRateLimited = 5,
    VesperFirefoxDLaunchStatusConfirmationRequired = 6,
    VesperFirefoxDLaunchStatusOpenFailedNoSafariFallback = 7
};

@interface VesperFirefoxDLaunchResult : NSObject
@property (nonatomic, assign, readonly) VesperFirefoxDLaunchStatus status;
@property (nonatomic, assign, readonly) BOOL opened;
@property (nonatomic, assign, readonly) BOOL safariFallbackUsed; // Always NO
@property (nonatomic, copy, readonly, nullable) NSURL *handoffURL;
@property (nonatomic, strong, readonly) VesperShieldEvaluation *evaluation;
@property (nonatomic, copy, readonly) NSString *detail;
@end

typedef void (^VesperFirefoxDConfirmCallback)(
    VesperShieldEvaluation *evaluation,
    NSString *handoffScheme,
    void (^decisionHandler)(BOOL approved)
);

@protocol VesperFirefoxDURLTransport <NSObject>
- (BOOL)canOpenSchemeURL:(NSURL *)schemeURL;
- (void)openURL:(NSURL *)url completionHandler:(void (^)(BOOL success))completion;
- (void)copyTextToPasteboard:(NSString *)text;
@end

@interface VesperFirefoxDLauncher : NSObject

@property (nonatomic, strong, readonly) VesperWebKitShieldBridge *shieldBridge;
@property (nonatomic, assign) BOOL strictMode; // Default YES
@property (nonatomic, assign) BOOL preferAliasScheme; // NO = firefoxd://, YES = firefox://
@property (nonatomic, assign) NSTimeInterval minimumRelaunchInterval; // Default 1.5s

- (instancetype)initWithShieldBridge:(nullable VesperWebKitShieldBridge *)shieldBridge
                           transport:(nullable id<VesperFirefoxDURLTransport>)transport NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;

/// RFC 3986 unreserved-only encoder constructing `firefoxd://open-url?url=...` (or `firefox://`).
+ (nullable NSURL *)buildHandoffURLForTarget:(NSString *)httpURLString useAliasScheme:(BOOL)useAlias;

/// Probes whether `firefoxd://` or `firefox://` is registered (caller Info.plist needs LSApplicationQueriesSchemes).
- (BOOL)isFirefoxDAvailable;

/// Full guarded launch: validates via shieldBridge -> confirmation callback -> opens FirefoxD
/// OR copies sanitized link when FirefoxD is missing (NEVER falls back to Safari!).
- (void)openExternalURLString:(NSString *)rawURL
                    navSource:(VesperLinkNavSource)navSource
                  userGesture:(BOOL)userGesture
                redirectDepth:(uint32_t)redirectDepth
          confirmationHandler:(nullable VesperFirefoxDConfirmCallback)confirmHandler
                   completion:(void (^)(VesperFirefoxDLaunchResult *result))completion;

@end

NS_ASSUME_NONNULL_END

#endif // VESPER_FIREFOXD_LAUNCHER_H
