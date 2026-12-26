// SPDX-License-Identifier: MIT
// VESPER — Independent WebKitShield Policy Bridge (ZERO Dopamine / ElleKit / RootHide dependency!)
// Embeds clean-room domain/URL/policy evaluation including the 17 preliminary risk-indicator domains
// (unverified third-party observations; local matching only — NEVER visited!).

#ifndef VESPER_WEBKIT_SHIELD_BRIDGE_H
#define VESPER_WEBKIT_SHIELD_BRIDGE_H

#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, VesperLinkDecision) {
    VesperLinkDecisionAllow = 0,
    VesperLinkDecisionDeny = 1,
    VesperLinkDecisionRequireConfirmation = 2,
    VesperLinkDecisionOpenExternal = 3,
    VesperLinkDecisionCopyOnly = 4
};

typedef NS_ENUM(NSInteger, VesperLinkReason) {
    VesperLinkReasonSafe = 0,
    VesperLinkReasonInvalidURL = 1,
    VesperLinkReasonUnsafeScheme = 2,
    VesperLinkReasonControlOrBidiChars = 3,
    VesperLinkReasonUserinfoSmuggling = 4,
    VesperLinkReasonPunycodeIDN = 5,
    VesperLinkReasonRiskIndicatorDomain = 6,
    VesperLinkReasonUserBlocklist = 7,
    VesperLinkReasonAutoOrRedirectSource = 8,
    VesperLinkReasonNoUserGesture = 9,
    VesperLinkReasonRedirectLoop = 10,
    VesperLinkReasonStrictExternalConfirmation = 11,
    VesperLinkReasonInsecureHTTP = 12,
    VesperLinkReasonFailClosed = 13
};

typedef NS_ENUM(NSInteger, VesperLinkNavSource) {
    VesperLinkNavSourceUnknown = 0,
    VesperLinkNavSourceUserTap = 1,
    VesperLinkNavSourceProgrammatic = 2,
    VesperLinkNavSourceRedirect = 3,
    VesperLinkNavSourceAdOrSponsored = 4,
    VesperLinkNavSourceDeepLink = 5
};

@interface VesperShieldEvaluation : NSObject

@property (nonatomic, assign, readonly) VesperLinkDecision decision;
@property (nonatomic, assign, readonly) VesperLinkReason reason;
@property (nonatomic, copy, readonly) NSString *sanitizedDisplayHost;
@property (nonatomic, copy, readonly) NSString *sanitizedScheme;
@property (nonatomic, copy, readonly) NSString *sanitizedDisplayURL;
@property (nonatomic, assign, readonly) BOOL isPunycodeIDN;
@property (nonatomic, assign, readonly) BOOL strippedSuspiciousChars;
@property (nonatomic, assign, readonly) BOOL matchesRiskIndicator;
@property (nonatomic, copy, readonly) NSString *detail;

@end

/// Pure userspace link-safety bridge — ZERO jailbreak / RootHide / ElleKit / WebKit dependencies.
@interface VesperWebKitShieldBridge : NSObject

/// Returns the 17 preliminary risk-indicator domains (local matching only; never visited).
+ (NSArray<NSString *> *)preliminaryRiskIndicatorDomains;

/// Exact or dot-boundary subdomain matcher (prevents `evil-example.com` vs `example.com`).
+ (BOOL)host:(NSString *)host matchesDomain:(NSString *)listedDomain;

/// Evaluates an outbound URL from a chat message or UI control.
- (VesperShieldEvaluation *)evaluateURLString:(NSString *)rawURL
                                    navSource:(VesperLinkNavSource)navSource
                                  userGesture:(BOOL)userGesture
                                redirectDepth:(uint32_t)redirectDepth
                                   strictMode:(BOOL)strictMode;

- (void)addBlockedDomain:(NSString *)domain;
- (void)removeBlockedDomain:(NSString *)domain;
- (void)addAllowedDomain:(NSString *)domain;
- (void)removeAllowedDomain:(NSString *)domain;
- (NSArray<NSString *> *)userBlockedDomains;
- (NSArray<NSString *> *)userAllowedDomains;
- (void)resetUserLists;

/// Returns sanitized summary stats (never contains raw URLs with query tokens or secrets).
- (NSDictionary<NSString *, NSNumber *> *)statsSnapshot;

@end

NS_ASSUME_NONNULL_END

#endif // VESPER_WEBKIT_SHIELD_BRIDGE_H
