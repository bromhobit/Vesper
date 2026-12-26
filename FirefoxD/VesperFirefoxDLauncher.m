// SPDX-License-Identifier: MIT
// VESPER — Safe External Handoff Launcher for FirefoxD Implementation.
// ZERO WebKit, ZERO @available, ZERO Safari fallback, ZERO cookie/auth forwarding.

#import "VesperFirefoxDLauncher.h"
#import <UIKit/UIKit.h>

NSString *const VesperFirefoxDBundleID = @"org.firefoxd.ios.gecko";
NSString *const VesperFirefoxDLegacyBundleID = @"org.neonbrowser.ios.gecko";
NSString *const VesperFirefoxDPrimaryScheme = @"firefoxd";
NSString *const VesperFirefoxDAliasScheme = @"firefox";

@interface VesperDefaultURLTransport : NSObject <VesperFirefoxDURLTransport>
@end

@implementation VesperDefaultURLTransport

- (BOOL)canOpenSchemeURL:(NSURL *)schemeURL {
    return [[UIApplication sharedApplication] canOpenURL:schemeURL];
}

- (void)openURL:(NSURL *)url completionHandler:(void (^)(BOOL success))completion {
    [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:^(BOOL success) {
        if (completion != nil) {
            completion(success);
        }
    }];
}

- (void)copyTextToPasteboard:(NSString *)text {
    [UIPasteboard generalPasteboard].string = text;
}

@end

@implementation VesperFirefoxDLaunchResult

- (instancetype)initWithStatus:(VesperFirefoxDLaunchStatus)status
                        opened:(BOOL)opened
                    handoffURL:(NSURL *)handoffURL
                    evaluation:(VesperShieldEvaluation *)evaluation
                        detail:(NSString *)detail {
    self = [super init];
    if (self) {
        _status = status;
        _opened = opened;
        _safariFallbackUsed = NO; // Invariant: NEVER auto-launch Safari.
        _handoffURL = handoffURL;
        _evaluation = evaluation;
        _detail = [detail copy];
    }
    return self;
}

@end

@interface VesperFirefoxDLauncher ()
@property (nonatomic, strong, readwrite) VesperWebKitShieldBridge *shieldBridge;
@property (nonatomic, strong) id<VesperFirefoxDURLTransport> transport;
@property (nonatomic, strong, nullable) NSDate *lastLaunchDate;
@end

@implementation VesperFirefoxDLauncher

- (instancetype)initWithShieldBridge:(VesperWebKitShieldBridge *)shieldBridge
                           transport:(id<VesperFirefoxDURLTransport>)transport {
    self = [super init];
    if (self) {
        _shieldBridge = shieldBridge ?: [[VesperWebKitShieldBridge alloc] init];
        _transport = transport ?: [[VesperDefaultURLTransport alloc] init];
        _strictMode = YES;
        _preferAliasScheme = NO;
        _minimumRelaunchInterval = 1.5;
    }
    return self;
}

+ (NSURL *)buildHandoffURLForTarget:(NSString *)httpURLString useAliasScheme:(BOOL)useAlias {
    if (httpURLString.length == 0) {
        return nil;
    }
    // RFC 3986 unreserved characters only so nested ?, &, =, # cannot inject outer parameters.
    NSCharacterSet *unreserved = [NSCharacterSet characterSetWithCharactersInString:
        @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"];
    NSString *encoded = [httpURLString stringByAddingPercentEncodingWithAllowedCharacters:unreserved];
    if (encoded.length == 0) {
        return nil;
    }
    NSString *scheme = useAlias ? VesperFirefoxDAliasScheme : VesperFirefoxDPrimaryScheme;
    NSString *full = [NSString stringWithFormat:@"%@://open-url?url=%@", scheme, encoded];
    return [NSURL URLWithString:full];
}

- (BOOL)isFirefoxDAvailable {
    NSURL *primary = [NSURL URLWithString:@"firefoxd://"];
    NSURL *alias = [NSURL URLWithString:@"firefox://"];
    if (primary != nil && [self.transport canOpenSchemeURL:primary]) {
        return YES;
    }
    if (alias != nil && [self.transport canOpenSchemeURL:alias]) {
        return YES;
    }
    return NO;
}

- (void)openExternalURLString:(NSString *)rawURL
                    navSource:(VesperLinkNavSource)navSource
                  userGesture:(BOOL)userGesture
                redirectDepth:(uint32_t)redirectDepth
          confirmationHandler:(VesperFirefoxDConfirmCallback)confirmHandler
                   completion:(void (^)(VesperFirefoxDLaunchResult *result))completion {
    VesperShieldEvaluation *eval = [self.shieldBridge evaluateURLString:rawURL
                                                              navSource:navSource
                                                            userGesture:userGesture
                                                          redirectDepth:redirectDepth
                                                             strictMode:self.strictMode];

    if (eval.decision == VesperLinkDecisionDeny) {
        completion([[VesperFirefoxDLaunchResult alloc] initWithStatus:VesperFirefoxDLaunchStatusDeniedPolicy
                                                               opened:NO
                                                           handoffURL:nil
                                                           evaluation:eval
                                                               detail:eval.detail]);
        return;
    }

    // Punycode / IDN domains default to Copy Link fallback without launching external app.
    if (eval.decision == VesperLinkDecisionCopyOnly) {
        [self.transport copyTextToPasteboard:eval.sanitizedDisplayURL];
        completion([[VesperFirefoxDLaunchResult alloc] initWithStatus:VesperFirefoxDLaunchStatusCopiedFallback
                                                               opened:NO
                                                           handoffURL:nil
                                                           evaluation:eval
                                                               detail:@"Copied punycode URL safely instead of auto-launching."]);
        return;
    }

    // Rapid relaunch rate limiting.
    NSDate *now = [NSDate date];
    if (self.lastLaunchDate != nil && [now timeIntervalSinceDate:self.lastLaunchDate] < self.minimumRelaunchInterval) {
        completion([[VesperFirefoxDLaunchResult alloc] initWithStatus:VesperFirefoxDLaunchStatusDeniedRateLimited
                                                               opened:NO
                                                           handoffURL:nil
                                                           evaluation:eval
                                                               detail:@"Rapid relaunch rate limit active."]);
        return;
    }

    BOOL useAlias = self.preferAliasScheme;
    NSURL *probePrimary = [NSURL URLWithString:@"firefoxd://"];
    NSURL *probeAlias = [NSURL URLWithString:@"firefox://"];
    BOOL primaryOK = (probePrimary != nil && [self.transport canOpenSchemeURL:probePrimary]);
    BOOL aliasOK = (probeAlias != nil && [self.transport canOpenSchemeURL:probeAlias]);

    if (!primaryOK && !aliasOK) {
        [self.transport copyTextToPasteboard:rawURL];
        completion([[VesperFirefoxDLaunchResult alloc] initWithStatus:VesperFirefoxDLaunchStatusUnavailableNoSafariFallback
                                                               opened:NO
                                                           handoffURL:nil
                                                           evaluation:eval
                                                               detail:@"FirefoxD not installed — copied link instead (no Safari fallback)."]);
        return;
    }

    if (useAlias && !aliasOK) {
        useAlias = NO;
    } else if (!useAlias && !primaryOK) {
        useAlias = YES;
    }

    NSString *handoffScheme = useAlias ? VesperFirefoxDAliasScheme : VesperFirefoxDPrimaryScheme;
    NSURL *handoffURL = [VesperFirefoxDLauncher buildHandoffURLForTarget:rawURL useAliasScheme:useAlias];
    if (handoffURL == nil) {
        completion([[VesperFirefoxDLaunchResult alloc] initWithStatus:VesperFirefoxDLaunchStatusDeniedPolicy
                                                               opened:NO
                                                           handoffURL:nil
                                                           evaluation:eval
                                                               detail:@"Failed to construct safe handoff URL."]);
        return;
    }

    void (^performOpen)(void) = ^{
        self.lastLaunchDate = [NSDate date];
        [self.transport openURL:handoffURL completionHandler:^(BOOL success) {
            VesperFirefoxDLaunchStatus st = success
                ? VesperFirefoxDLaunchStatusOpened
                : VesperFirefoxDLaunchStatusOpenFailedNoSafariFallback;
            completion([[VesperFirefoxDLaunchResult alloc] initWithStatus:st
                                                                   opened:success
                                                               handoffURL:handoffURL
                                                               evaluation:eval
                                                                   detail:(success ? @"Opened in FirefoxD." : @"Launch failed; no Safari fallback.")]);
        }];
    };

    if (eval.decision == VesperLinkDecisionRequireConfirmation) {
        if (confirmHandler == nil) {
            completion([[VesperFirefoxDLaunchResult alloc] initWithStatus:VesperFirefoxDLaunchStatusConfirmationRequired
                                                                   opened:NO
                                                               handoffURL:nil
                                                               evaluation:eval
                                                                   detail:@"Fail-closed: confirmation handler required."]);
            return;
        }
        confirmHandler(eval, handoffScheme, ^(BOOL approved) {
            if (!approved) {
                completion([[VesperFirefoxDLaunchResult alloc] initWithStatus:VesperFirefoxDLaunchStatusDeniedUserCancelled
                                                                       opened:NO
                                                                   handoffURL:nil
                                                                   evaluation:eval
                                                                       detail:@"User cancelled external handoff."]);
                return;
            }
            performOpen();
        });
        return;
    }

    performOpen();
}

@end
