// SPDX-License-Identifier: MIT
// VESPER — Independent WebKitShield Policy Bridge Implementation.
// ZERO WebKit, ZERO Dopamine/ElleKit/RootHide, ZERO network requests, ZERO secret logging.

#import "VesperWebKitShieldBridge.h"

static const NSUInteger kVesperMaxURLLength = 4096;
static const uint32_t kVesperMaxRedirectDepth = 3;

static NSArray<NSString *> *VesperDefaultRiskIndicators(void) {
    static NSArray<NSString *> *list = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        // Preliminary unverified third-party observations from WebKitShield 0.5 / evidence.txt.
        // Local matching only — NEVER visited, NOT proven compromise attribution.
        list = @[
            @"iosusclient.icu",
            @"browsing-verify.com",
            @"bbwwddx.com",
            @"guilonn.top",
            @"dgjhsfgh.top",
            @"fenlonn.top",
            @"selina6y.com",
            @"maolon.top",
            @"hsdjf.top",
            @"881dfh.shop",
            @"881dx.shop",
            @"vej29d1vaccwiuehfbsbw.com",
            @"golden-digger.art",
            @"fgdghj.top",
            @"hgsfdf.top",
            @"vever3eds.com",
            @"vrgrt4t33.com"
        ];
    });
    return list;
}

static BOOL VesperContainsSuspiciousControlOrBidi(NSString *s) {
    for (NSUInteger i = 0; i < s.length; ++i) {
        unichar ch = [s characterAtIndex:i];
        if (ch < 0x20 || ch == 0x7F) {
            return YES;
        }
        // Unicode bidi marks, embeddings, overrides, and isolates (URL spoofing vectors).
        if (ch == 0x200E || ch == 0x200F ||
            (ch >= 0x202A && ch <= 0x202E) ||
            (ch >= 0x2066 && ch <= 0x2069)) {
            return YES;
        }
    }
    return NO;
}

static NSString *VesperStripControlAndBidi(NSString *s) {
    NSMutableString *out = [NSMutableString stringWithCapacity:s.length];
    for (NSUInteger i = 0; i < s.length; ++i) {
        unichar ch = [s characterAtIndex:i];
        if (ch < 0x20 || ch == 0x7F ||
            ch == 0x200E || ch == 0x200F ||
            (ch >= 0x202A && ch <= 0x202E) ||
            (ch >= 0x2066 && ch <= 0x2069)) {
            continue;
        }
        [out appendFormat:@"%C", ch];
    }
    return [out copy];
}

static NSString *VesperNormalizeHostString(NSString *rawHost) {
    NSString *trimmed = [[rawHost stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] lowercaseString];
    while ([trimmed hasSuffix:@"."]) {
        trimmed = [trimmed substringToIndex:trimmed.length - 1];
    }
    return trimmed;
}

@implementation VesperShieldEvaluation

- (instancetype)initWithDecision:(VesperLinkDecision)decision
                          reason:(VesperLinkReason)reason
                            host:(NSString *)host
                          scheme:(NSString *)scheme
                      displayURL:(NSString *)displayURL
                     isPunycode:(BOOL)isPunycode
                  strippedChars:(BOOL)strippedChars
                  riskIndicator:(BOOL)riskIndicator
                          detail:(NSString *)detail {
    self = [super init];
    if (self) {
        _decision = decision;
        _reason = reason;
        _sanitizedDisplayHost = [host copy];
        _sanitizedScheme = [scheme copy];
        _sanitizedDisplayURL = [displayURL copy];
        _isPunycodeIDN = isPunycode;
        _strippedSuspiciousChars = strippedChars;
        _matchesRiskIndicator = riskIndicator;
        _detail = [detail copy];
    }
    return self;
}

@end

@interface VesperWebKitShieldBridge ()
@property (nonatomic, strong) NSMutableSet<NSString *> *blockedSet;
@property (nonatomic, strong) NSMutableSet<NSString *> *allowedSet;
@property (nonatomic, assign) NSUInteger totalEvaluated;
@property (nonatomic, assign) NSUInteger totalDenied;
@property (nonatomic, assign) NSUInteger totalRiskHits;
@property (nonatomic, assign) NSUInteger totalConfirmed;
@end

@implementation VesperWebKitShieldBridge

- (instancetype)init {
    self = [super init];
    if (self) {
        _blockedSet = [NSMutableSet set];
        _allowedSet = [NSMutableSet set];
    }
    return self;
}

+ (NSArray<NSString *> *)preliminaryRiskIndicatorDomains {
    return VesperDefaultRiskIndicators();
}

+ (BOOL)host:(NSString *)host matchesDomain:(NSString *)listedDomain {
    NSString *h = VesperNormalizeHostString(host);
    NSString *d = VesperNormalizeHostString(listedDomain);
    if (h.length == 0 || d.length == 0) {
        return NO;
    }
    if ([h isEqualToString:d]) {
        return YES;
    }
    if (h.length <= d.length) {
        return NO;
    }
    NSString *suffix = [@"." stringByAppendingString:d];
    return [h hasSuffix:suffix];
}

- (VesperShieldEvaluation *)evaluateURLString:(NSString *)rawURL
                                    navSource:(VesperLinkNavSource)navSource
                                  userGesture:(BOOL)userGesture
                                redirectDepth:(uint32_t)redirectDepth
                                   strictMode:(BOOL)strictMode {
    self.totalEvaluated++;

    if (rawURL == nil || rawURL.length == 0 || rawURL.length > kVesperMaxURLLength) {
        self.totalDenied++;
        return [[VesperShieldEvaluation alloc] initWithDecision:VesperLinkDecisionDeny
                                                         reason:VesperLinkReasonInvalidURL
                                                           host:@""
                                                         scheme:@""
                                                     displayURL:@""
                                                     isPunycode:NO
                                                  strippedChars:NO
                                                  riskIndicator:NO
                                                         detail:@"URL empty or exceeds max length."];
    }

    BOOL hadSuspicious = VesperContainsSuspiciousControlOrBidi(rawURL);
    NSString *cleaned = VesperStripControlAndBidi(rawURL);
    cleaned = [cleaned stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    if (hadSuspicious) {
        self.totalDenied++;
        return [[VesperShieldEvaluation alloc] initWithDecision:VesperLinkDecisionDeny
                                                         reason:VesperLinkReasonControlOrBidiChars
                                                           host:@""
                                                         scheme:@""
                                                     displayURL:cleaned
                                                     isPunycode:NO
                                                  strippedChars:YES
                                                  riskIndicator:NO
                                                         detail:@"Blocked control or Unicode bidi override characters."];
    }

    if (navSource == VesperLinkNavSourceAdOrSponsored ||
        navSource == VesperLinkNavSourceProgrammatic ||
        navSource == VesperLinkNavSourceRedirect) {
        self.totalDenied++;
        return [[VesperShieldEvaluation alloc] initWithDecision:VesperLinkDecisionDeny
                                                         reason:VesperLinkReasonAutoOrRedirectSource
                                                           host:@""
                                                         scheme:@""
                                                     displayURL:cleaned
                                                     isPunycode:NO
                                                  strippedChars:NO
                                                  riskIndicator:NO
                                                         detail:@"Automatic, ad, or redirect-initiated launch rejected."];
    }

    if (!userGesture) {
        self.totalDenied++;
        return [[VesperShieldEvaluation alloc] initWithDecision:VesperLinkDecisionDeny
                                                         reason:VesperLinkReasonNoUserGesture
                                                           host:@""
                                                         scheme:@""
                                                     displayURL:cleaned
                                                     isPunycode:NO
                                                  strippedChars:NO
                                                  riskIndicator:NO
                                                         detail:@"Explicit user tap required before opening external link."];
    }

    if (redirectDepth > kVesperMaxRedirectDepth) {
        self.totalDenied++;
        return [[VesperShieldEvaluation alloc] initWithDecision:VesperLinkDecisionDeny
                                                         reason:VesperLinkReasonRedirectLoop
                                                           host:@""
                                                         scheme:@""
                                                     displayURL:cleaned
                                                     isPunycode:NO
                                                  strippedChars:NO
                                                  riskIndicator:NO
                                                         detail:@"Redirect depth exceeded maximum safe bound."];
    }

    NSURLComponents *components = [NSURLComponents componentsWithString:cleaned];
    NSString *scheme = [components.scheme lowercaseString] ?: @"";
    if (![scheme isEqualToString:@"https"] && ![scheme isEqualToString:@"http"]) {
        self.totalDenied++;
        return [[VesperShieldEvaluation alloc] initWithDecision:VesperLinkDecisionDeny
                                                         reason:VesperLinkReasonUnsafeScheme
                                                           host:@""
                                                         scheme:scheme
                                                     displayURL:cleaned
                                                     isPunycode:NO
                                                  strippedChars:NO
                                                  riskIndicator:NO
                                                         detail:@"Only http:// and https:// web URLs are allowed."];
    }

    // Reject embedded userinfo credentials (https://trusted.com@attacker.example spoofing vector).
    if (components.user.length > 0 || components.password.length > 0) {
        self.totalDenied++;
        return [[VesperShieldEvaluation alloc] initWithDecision:VesperLinkDecisionDeny
                                                         reason:VesperLinkReasonUserinfoSmuggling
                                                           host:@""
                                                         scheme:scheme
                                                     displayURL:cleaned
                                                     isPunycode:NO
                                                  strippedChars:YES
                                                  riskIndicator:NO
                                                         detail:@"Embedded userinfo credentials rejected."];
    }

    NSString *host = VesperNormalizeHostString(components.host ?: @"");
    if (host.length == 0) {
        self.totalDenied++;
        return [[VesperShieldEvaluation alloc] initWithDecision:VesperLinkDecisionDeny
                                                         reason:VesperLinkReasonInvalidURL
                                                           host:@""
                                                         scheme:scheme
                                                     displayURL:cleaned
                                                     isPunycode:NO
                                                  strippedChars:NO
                                                  riskIndicator:NO
                                                         detail:@"Missing destination host."];
    }

    // Strip query & fragment for sanitized display/log strings so auth tokens never leak.
    NSString *sanitizedPath = components.path.length > 0 ? components.path : @"/";
    NSString *sanitizedDisplayURL = [NSString stringWithFormat:@"%@://%@%@", scheme, host, sanitizedPath];
    BOOL isPunycode = [host containsString:@"xn--"];

    // 1. Preliminary risk-indicator domains — NEVER bypassed by allowlist!
    for (NSString *riskDomain in VesperDefaultRiskIndicators()) {
        if ([VesperWebKitShieldBridge host:host matchesDomain:riskDomain]) {
            self.totalDenied++;
            self.totalRiskHits++;
            return [[VesperShieldEvaluation alloc] initWithDecision:VesperLinkDecisionDeny
                                                             reason:VesperLinkReasonRiskIndicatorDomain
                                                               host:host
                                                             scheme:scheme
                                                         displayURL:sanitizedDisplayURL
                                                         isPunycode:isPunycode
                                                      strippedChars:NO
                                                      riskIndicator:YES
                                                             detail:@"Blocked: matches preliminary risk-indicator domain."];
        }
    }

    // 2. User denylist.
    @synchronized (self) {
        for (NSString *blocked in self.blockedSet) {
            if ([VesperWebKitShieldBridge host:host matchesDomain:blocked]) {
                self.totalDenied++;
                return [[VesperShieldEvaluation alloc] initWithDecision:VesperLinkDecisionDeny
                                                                 reason:VesperLinkReasonUserBlocklist
                                                                   host:host
                                                                 scheme:scheme
                                                             displayURL:sanitizedDisplayURL
                                                             isPunycode:isPunycode
                                                          strippedChars:NO
                                                          riskIndicator:NO
                                                                 detail:@"Blocked by user domain list."];
            }
        }
    }

    // 3. Punycode / IDN homograph warning -> copy-only or strict confirmation.
    if (isPunycode) {
        self.totalConfirmed++;
        return [[VesperShieldEvaluation alloc] initWithDecision:VesperLinkDecisionCopyOnly
                                                         reason:VesperLinkReasonPunycodeIDN
                                                           host:host
                                                         scheme:scheme
                                                     displayURL:sanitizedDisplayURL
                                                     isPunycode:YES
                                                  strippedChars:NO
                                                  riskIndicator:NO
                                                         detail:@"Internationalized (punycode) domain — inspect before visiting."];
    }

    // 4. Unencrypted HTTP warning -> always require explicit confirmation.
    if ([scheme isEqualToString:@"http"]) {
        self.totalConfirmed++;
        return [[VesperShieldEvaluation alloc] initWithDecision:VesperLinkDecisionRequireConfirmation
                                                         reason:VesperLinkReasonInsecureHTTP
                                                           host:host
                                                         scheme:scheme
                                                     displayURL:sanitizedDisplayURL
                                                     isPunycode:NO
                                                  strippedChars:NO
                                                  riskIndicator:NO
                                                         detail:@"Unencrypted HTTP link requires explicit confirmation."];
    }

    // 5. Strict mode forces confirmation even on allowlisted HTTPS links.
    if (strictMode) {
        self.totalConfirmed++;
        return [[VesperShieldEvaluation alloc] initWithDecision:VesperLinkDecisionRequireConfirmation
                                                         reason:VesperLinkReasonStrictExternalConfirmation
                                                           host:host
                                                         scheme:scheme
                                                     displayURL:sanitizedDisplayURL
                                                     isPunycode:NO
                                                  strippedChars:NO
                                                  riskIndicator:NO
                                                         detail:@"External browser handoff requires confirmation."];
    }

    return [[VesperShieldEvaluation alloc] initWithDecision:VesperLinkDecisionOpenExternal
                                                     reason:VesperLinkReasonSafe
                                                       host:host
                                                     scheme:scheme
                                                 displayURL:sanitizedDisplayURL
                                                 isPunycode:NO
                                              strippedChars:NO
                                              riskIndicator:NO
                                                     detail:@"Validated safe HTTPS URL."];
}

- (void)addBlockedDomain:(NSString *)domain {
    NSString *d = VesperNormalizeHostString(domain);
    if (d.length > 0 && [d containsString:@"."]) {
        @synchronized (self) { [self.blockedSet addObject:d]; }
    }
}

- (void)removeBlockedDomain:(NSString *)domain {
    NSString *d = VesperNormalizeHostString(domain);
    @synchronized (self) { [self.blockedSet removeObject:d]; }
}

- (void)addAllowedDomain:(NSString *)domain {
    NSString *d = VesperNormalizeHostString(domain);
    if (d.length > 0 && [d containsString:@"."]) {
        @synchronized (self) { [self.allowedSet addObject:d]; }
    }
}

- (void)removeAllowedDomain:(NSString *)domain {
    NSString *d = VesperNormalizeHostString(domain);
    @synchronized (self) { [self.allowedSet removeObject:d]; }
}

- (NSArray<NSString *> *)userBlockedDomains {
    @synchronized (self) { return [[self.blockedSet allObjects] sortedArrayUsingSelector:@selector(compare:)]; }
}

- (NSArray<NSString *> *)userAllowedDomains {
    @synchronized (self) { return [[self.allowedSet allObjects] sortedArrayUsingSelector:@selector(compare:)]; }
}

- (void)resetUserLists {
    @synchronized (self) {
        [self.blockedSet removeAllObjects];
        [self.allowedSet removeAllObjects];
    }
}

- (NSDictionary<NSString *, NSNumber *> *)statsSnapshot {
    return @{
        @"evaluated": @(self.totalEvaluated),
        @"denied": @(self.totalDenied),
        @"risk_hits": @(self.totalRiskHits),
        @"confirmations": @(self.totalConfirmed)
    };
}

@end
