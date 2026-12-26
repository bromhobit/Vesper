// SPDX-License-Identifier: MIT
// VESPER — SecurityCenter Implementation.
// Uses platform-standard LAContext, Keychain (kSecAttrAccessibleWhenUnlockedThisDeviceOnly),
// and CommonCrypto SHA-256 with random 16-byte salt (SecRandomCopyBytes) for local PIN verifier.
// ZERO custom encryption, ZERO secret logging, ZERO @available, ZERO WebKit.

#import "VesperSecurityCenter.h"

#import <CommonCrypto/CommonDigest.h>
#import <LocalAuthentication/LocalAuthentication.h>
#import <Security/Security.h>

static NSString *const kVesperKeychainService = @"org.vesper.ios.security";
static NSString *const kVesperPINVerifierAccount = @"local_pin_verifier_v1";
static const size_t kVesperPINSaltLength = 16;

static NSData *VesperSHA256Bytes(NSData *salt, NSString *secret) {
    NSData *secretBytes = [secret dataUsingEncoding:NSUTF8StringEncoding];
    NSMutableData *combined = [NSMutableData dataWithCapacity:salt.length + secretBytes.length];
    [combined appendData:salt];
    [combined appendData:secretBytes];
    uint8_t digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(combined.bytes, (CC_LONG)combined.length, digest);
    return [NSData dataWithBytes:digest length:sizeof(digest)];
}

static BOOL VesperConstantTimeEqual(NSData *a, NSData *b) {
    if (a.length != b.length || a.length == 0) {
        return NO;
    }
    const uint8_t *pa = (const uint8_t *)a.bytes;
    const uint8_t *pb = (const uint8_t *)b.bytes;
    uint8_t diff = 0;
    for (NSUInteger i = 0; i < a.length; ++i) {
        diff |= (uint8_t)(pa[i] ^ pb[i]);
    }
    return diff == 0;
}

@implementation VesperAuthSessionRecord

- (instancetype)initWithSessionHash:(NSString *)sessionHash
                        deviceModel:(NSString *)deviceModel
                           platform:(NSString *)platform
                          createdAt:(NSDate *)createdAt
                          isCurrent:(BOOL)isCurrent {
    self = [super init];
    if (self) {
        _sessionHash = [sessionHash copy];
        _deviceModel = [deviceModel copy];
        _platform = [platform copy];
        _createdAt = createdAt;
        _isCurrent = isCurrent;
    }
    return self;
}

@end

@implementation VesperAuthErrorAdvice

- (instancetype)initWithKind:(VesperAuthErrorKind)kind
           retryAfterSeconds:(uint32_t)retryAfterSeconds
          requiresUserReauth:(BOOL)requiresUserReauth
       triggersSecurityAlert:(BOOL)triggersSecurityAlert
                 safeMessage:(NSString *)safeMessage {
    self = [super init];
    if (self) {
        _kind = kind;
        _retryAfterSeconds = retryAfterSeconds;
        _requiresUserReauth = requiresUserReauth;
        _triggersSecurityAlert = triggersSecurityAlert;
        _safeMessage = [safeMessage copy];
    }
    return self;
}

@end

@implementation VesperSecurityCenterPolicy

- (instancetype)init {
    self = [super init];
    if (self) {
        _biometricUnlockEnabled = YES;
        _pinLockEnabled = NO;
        _autoLockTimeout = 60.0;
        _appSwitcherBlurEnabled = YES;
        _hideNotificationPreviews = YES;
        _requireConfirmForQRLogin = YES;
        _twoFactorEnforcementWarn = YES;
        _lockedAccountIDs = [NSSet set];
        _lockedChatIDs = [NSSet set];
    }
    return self;
}

- (BOOL)isAccountLocked:(NSString *)accountID {
    return (accountID.length > 0) && [self.lockedAccountIDs containsObject:accountID];
}

- (BOOL)isChatLocked:(int64_t)chatID {
    return [self.lockedChatIDs containsObject:@(chatID)];
}

@end

@interface VesperSecurityCenter ()
@property (nonatomic, strong, readwrite) VesperSecurityCenterPolicy *policy;
@property (nonatomic, assign, readwrite) BOOL isAppLocked;
@property (nonatomic, strong, nullable) NSDate *backgroundEnteredAt;
@property (nonatomic, strong) NSDate *lastUserActivityAt;
@property (nonatomic, strong) NSMutableSet<NSString *> *knownSessionHashes;
@end

@implementation VesperSecurityCenter

- (instancetype)init {
    return [self initWithPolicy:nil];
}

- (instancetype)initWithPolicy:(VesperSecurityCenterPolicy *)policy {
    self = [super init];
    if (self) {
        _policy = policy ?: [[VesperSecurityCenterPolicy alloc] init];
        _isAppLocked = NO;
        _lastUserActivityAt = [NSDate date];
        _knownSessionHashes = [NSMutableSet set];
    }
    return self;
}

#pragma mark - Biometrics (LAContext)

- (BOOL)canEvaluateBiometricsWithError:(NSError **)error {
    LAContext *ctx = [[LAContext alloc] init];
    return [ctx canEvaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics error:error];
}

- (void)authenticateWithBiometricsReason:(NSString *)reason
                              completion:(void (^)(BOOL success, NSError *error))completion {
    LAContext *ctx = [[LAContext alloc] init];
    NSError *capErr = nil;
    if (![ctx canEvaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics error:&capErr]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(NO, capErr);
        });
        return;
    }
    [ctx evaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics
        localizedReason:(reason.length > 0 ? reason : @"Unlock Vesper")
                  reply:^(BOOL success, NSError *evalErr) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (success) {
                [self markUnlocked];
            }
            completion(success, evalErr);
        });
    }];
}

#pragma mark - Keychain Salted Local PIN Verifier

- (NSDictionary *)baseKeychainQuery {
    return @{
        (__bridge id)kSecClass: (__bridge id)kSecClassGenericPassword,
        (__bridge id)kSecAttrService: kVesperKeychainService,
        (__bridge id)kSecAttrAccount: kVesperPINVerifierAccount
    };
}

- (BOOL)configureLocalPIN:(NSString *)pin error:(NSError **)error {
    if (pin.length < 4 || pin.length > 16) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:@"org.vesper.security"
                                         code:1
                                     userInfo:@{NSLocalizedDescriptionKey: @"PIN must be 4 to 16 characters."}];
        }
        return NO;
    }

    uint8_t saltBuf[kVesperPINSaltLength];
    if (SecRandomCopyBytes(kSecRandomDefault, kVesperPINSaltLength, saltBuf) != errSecSuccess) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:@"org.vesper.security"
                                         code:2
                                     userInfo:@{NSLocalizedDescriptionKey: @"CSPRNG failure generating PIN salt."}];
        }
        return NO;
    }

    NSData *salt = [NSData dataWithBytes:saltBuf length:kVesperPINSaltLength];
    NSData *hash = VesperSHA256Bytes(salt, pin);
    NSMutableData *record = [NSMutableData dataWithCapacity:salt.length + hash.length];
    [record appendData:salt];
    [record appendData:hash];

    SecItemDelete((__bridge CFDictionaryRef)[self baseKeychainQuery]);

    NSMutableDictionary *addQuery = [[self baseKeychainQuery] mutableCopy];
    addQuery[(__bridge id)kSecValueData] = record;
    addQuery[(__bridge id)kSecAttrAccessible] = (__bridge id)kSecAttrAccessibleWhenUnlockedThisDeviceOnly;

    OSStatus st = SecItemAdd((__bridge CFDictionaryRef)addQuery, NULL);
    if (st != errSecSuccess) {
        if (error != NULL) {
            *error = [NSError errorWithDomain:@"org.vesper.security"
                                         code:st
                                     userInfo:@{NSLocalizedDescriptionKey: @"Unable to store PIN verifier in Keychain."}];
        }
        return NO;
    }
    self.policy.pinLockEnabled = YES;
    return YES;
}

- (NSData *)loadStoredPINRecord {
    NSMutableDictionary *q = [[self baseKeychainQuery] mutableCopy];
    q[(__bridge id)kSecReturnData] = @YES;
    q[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitOne;
    CFTypeRef result = NULL;
    OSStatus st = SecItemCopyMatching((__bridge CFDictionaryRef)q, &result);
    if (st != errSecSuccess || result == NULL) {
        return nil;
    }
    return (__bridge_transfer NSData *)result;
}

- (BOOL)verifyLocalPIN:(NSString *)pin {
    NSData *record = [self loadStoredPINRecord];
    if (record == nil || record.length != (kVesperPINSaltLength + CC_SHA256_DIGEST_LENGTH) || pin.length == 0) {
        return NO;
    }
    NSData *salt = [record subdataWithRange:NSMakeRange(0, kVesperPINSaltLength)];
    NSData *expectedHash = [record subdataWithRange:NSMakeRange(kVesperPINSaltLength, CC_SHA256_DIGEST_LENGTH)];
    NSData *actualHash = VesperSHA256Bytes(salt, pin);
    BOOL ok = VesperConstantTimeEqual(expectedHash, actualHash);
    if (ok) {
        [self markUnlocked];
    }
    return ok;
}

- (BOOL)clearLocalPIN {
    OSStatus st = SecItemDelete((__bridge CFDictionaryRef)[self baseKeychainQuery]);
    self.policy.pinLockEnabled = NO;
    return (st == errSecSuccess || st == errSecItemNotFound);
}

- (BOOL)hasLocalPIN {
    return ([self loadStoredPINRecord] != nil);
}

#pragma mark - Auto-Lock Lifecycle

- (void)noteAppDidEnterBackground {
    self.backgroundEnteredAt = [NSDate date];
}

- (void)noteUserActivity {
    self.lastUserActivityAt = [NSDate date];
}

- (BOOL)shouldLockAfterBackgroundInterval:(NSTimeInterval)elapsed {
    if (!self.policy.biometricUnlockEnabled && !self.policy.pinLockEnabled) {
        return NO;
    }
    return elapsed >= self.policy.autoLockTimeout;
}

- (void)lockAppWithReason:(VesperLockReason)reason {
    (void)reason;
    self.isAppLocked = YES;
}

- (void)markUnlocked {
    self.isAppLocked = NO;
    self.backgroundEnteredAt = nil;
    self.lastUserActivityAt = [NSDate date];
}

#pragma mark - Session Monitor (non-secret hashes only)

- (NSArray<VesperAuthSessionRecord *> *)detectNewSessionsFromSnapshot:(NSArray<VesperAuthSessionRecord *> *)currentSessions {
    if (self.knownSessionHashes.count == 0) {
        return @[];
    }
    NSMutableArray<VesperAuthSessionRecord *> *added = [NSMutableArray array];
    for (VesperAuthSessionRecord *rec in currentSessions) {
        if (!rec.isCurrent && rec.sessionHash.length > 0 && ![self.knownSessionHashes containsObject:rec.sessionHash]) {
            [added addObject:rec];
        }
    }
    return [added copy];
}

- (void)commitKnownSessions:(NSArray<VesperAuthSessionRecord *> *)sessions {
    [self.knownSessionHashes removeAllObjects];
    for (VesperAuthSessionRecord *rec in sessions) {
        if (rec.sessionHash.length > 0) {
            [self.knownSessionHashes addObject:rec.sessionHash];
        }
    }
}

#pragma mark - QR Auth Confirmation Guard

- (BOOL)validateQRAuthURI:(NSString *)rawURI
             userApproved:(BOOL)userApproved
                outReason:(NSString **)outReason {
    NSString *trimmed = [rawURI stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (![trimmed hasPrefix:@"tg://login?token="]) {
        if (outReason != NULL) { *outReason = @"Rejected non-standard QR login URI."; }
        return NO;
    }
    if (self.policy.requireConfirmForQRLogin && !userApproved) {
        if (outReason != NULL) { *outReason = @"Explicit user confirmation required before QR device login."; }
        return NO;
    }
    if (outReason != NULL) { *outReason = @"QR login approved by user."; }
    return YES;
}

#pragma mark - Telegram MTProto Auth Error Classifier

+ (VesperAuthErrorAdvice *)classifyTelegramAuthError:(NSString *)rpcErrorText
                                       waitSeconds:(uint32_t)waitSeconds {
    NSString *upper = [(rpcErrorText ?: @"") uppercaseString];
    if ([upper containsString:@"FLOOD_WAIT"]) {
        uint32_t safeWait = MAX(waitSeconds, 1u);
        return [[VesperAuthErrorAdvice alloc] initWithKind:VesperAuthErrorFloodWait
                                         retryAfterSeconds:safeWait
                                        requiresUserReauth:NO
                                     triggersSecurityAlert:NO
                                               safeMessage:[NSString stringWithFormat:@"Rate limited (FLOOD_WAIT). Retry after %u seconds.", safeWait]];
    }
    if ([upper containsString:@"SESSION_REVOKED"]) {
        return [[VesperAuthErrorAdvice alloc] initWithKind:VesperAuthErrorSessionRevoked
                                         retryAfterSeconds:0
                                        requiresUserReauth:YES
                                     triggersSecurityAlert:YES
                                               safeMessage:@"Session revoked on Telegram server. Review active sessions on a trusted device and sign in again."];
    }
    if ([upper containsString:@"AUTH_KEY_UNREGISTERED"]) {
        return [[VesperAuthErrorAdvice alloc] initWithKind:VesperAuthErrorAuthKeyUnregistered
                                         retryAfterSeconds:0
                                        requiresUserReauth:YES
                                     triggersSecurityAlert:YES
                                               safeMessage:@"Authorization key is unregistered. Re-authentication required."];
    }
    if ([upper containsString:@"AUTH_KEY_DUPLICATED"]) {
        return [[VesperAuthErrorAdvice alloc] initWithKind:VesperAuthErrorAuthKeyDuplicated
                                         retryAfterSeconds:0
                                        requiresUserReauth:YES
                                     triggersSecurityAlert:YES
                                               safeMessage:@"Authorization key conflict detected (AUTH_KEY_DUPLICATED). Stop cloning session storage and re-authenticate."];
    }
    if ([upper containsString:@"SESSION_PASSWORD_NEEDED"]) {
        return [[VesperAuthErrorAdvice alloc] initWithKind:VesperAuthErrorTwoFARequired
                                         retryAfterSeconds:0
                                        requiresUserReauth:NO
                                     triggersSecurityAlert:NO
                                               safeMessage:@"Two-factor cloud password required."];
    }
    return [[VesperAuthErrorAdvice alloc] initWithKind:VesperAuthErrorUnknown
                                     retryAfterSeconds:0
                                    requiresUserReauth:NO
                                 triggersSecurityAlert:NO
                                           safeMessage:@"Unhandled authentication error."];
}

+ (NSString *)redactPotentialSecrets:(NSString *)input {
    if (input.length == 0) {
        return @"";
    }
    NSRegularExpression *re = [NSRegularExpression
        regularExpressionWithPattern:@"(token|auth|session|key|password|secret|code)=[^&\\s]+"
                             options:NSRegularExpressionCaseInsensitive
                               error:nil];
    return [re stringByReplacingMatchesInString:input
                                        options:0
                                          range:NSMakeRange(0, input.length)
                                   withTemplate:@"$1=[REDACTED]"];
}

@end
