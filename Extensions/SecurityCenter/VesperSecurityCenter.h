// SPDX-License-Identifier: MIT
// VESPER — SecurityCenter (Face ID / PIN, Keychain, Auto-Lock, Privacy Blur,
// Session Monitor, 2FA/QR Auth Guards, Telegram Auth Error Handlers).
// Zero custom crypto (uses iOS Keychain + CommonCrypto SHA-256 only for PIN verifier + LAContext).
// Zero secret logging. Zero @available. Zero WebKit.

#ifndef VESPER_SECURITY_CENTER_H
#define VESPER_SECURITY_CENTER_H

#import <Foundation/Foundation.h>
#include <stdbool.h>
#include <stdint.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, VesperAuthErrorKind) {
    VesperAuthErrorNone = 0,
    VesperAuthErrorFloodWait = 1,
    VesperAuthErrorSessionRevoked = 2,
    VesperAuthErrorAuthKeyUnregistered = 3,
    VesperAuthErrorAuthKeyDuplicated = 4,
    VesperAuthErrorTwoFARequired = 5,
    VesperAuthErrorUnknown = 6
};

typedef NS_ENUM(NSInteger, VesperLockReason) {
    VesperLockReasonAppBackgrounded = 0,
    VesperLockReasonInactivityTimeout = 1,
    VesperLockReasonManual = 2,
    VesperLockReasonPerAccountSwitch = 3,
    VesperLockReasonPerChatGuard = 4
};

@interface VesperAuthSessionRecord : NSObject
@property (nonatomic, copy, readonly) NSString *sessionHash; // Non-reversible hash — never raw auth key!
@property (nonatomic, copy, readonly) NSString *deviceModel;
@property (nonatomic, copy, readonly) NSString *platform;
@property (nonatomic, strong, readonly) NSDate *createdAt;
@property (nonatomic, assign, readonly) BOOL isCurrent;
- (instancetype)initWithSessionHash:(NSString *)sessionHash
                        deviceModel:(NSString *)deviceModel
                           platform:(NSString *)platform
                          createdAt:(NSDate *)createdAt
                          isCurrent:(BOOL)isCurrent NS_DESIGNATED_INITIALIZER;
- (instancetype)init NS_UNAVAILABLE;
@end

@interface VesperAuthErrorAdvice : NSObject
@property (nonatomic, assign, readonly) VesperAuthErrorKind kind;
@property (nonatomic, assign, readonly) uint32_t retryAfterSeconds;
@property (nonatomic, assign, readonly) BOOL requiresUserReauth;
@property (nonatomic, assign, readonly) BOOL triggersSecurityAlert;
@property (nonatomic, copy, readonly) NSString *safeMessage; // Never contains raw RPC secrets/tokens
@end

@interface VesperSecurityCenterPolicy : NSObject

@property (nonatomic, assign) BOOL biometricUnlockEnabled;     // Default YES if device supports Face ID / Touch ID
@property (nonatomic, assign) BOOL pinLockEnabled;             // Local salted SHA-256 verifier in Keychain
@property (nonatomic, assign) NSTimeInterval autoLockTimeout;  // Default 60s
@property (nonatomic, assign) BOOL appSwitcherBlurEnabled;     // Default YES
@property (nonatomic, assign) BOOL hideNotificationPreviews;   // Default YES
@property (nonatomic, assign) BOOL requireConfirmForQRLogin;   // Default YES
@property (nonatomic, assign) BOOL twoFactorEnforcementWarn;   // Default YES

@property (nonatomic, copy) NSSet<NSString *> *lockedAccountIDs;
@property (nonatomic, copy) NSSet<NSNumber *> *lockedChatIDs;

- (BOOL)isAccountLocked:(NSString *)accountID;
- (BOOL)isChatLocked:(int64_t)chatID;

@end

@interface VesperSecurityCenter : NSObject

@property (nonatomic, strong, readonly) VesperSecurityCenterPolicy *policy;
@property (nonatomic, assign, readonly) BOOL isAppLocked;

- (instancetype)initWithPolicy:(nullable VesperSecurityCenterPolicy *)policy NS_DESIGNATED_INITIALIZER;

// Face ID / Biometrics (LAContext)
- (BOOL)canEvaluateBiometricsWithError:(NSError *_Nullable *_Nullable)error;
- (void)authenticateWithBiometricsReason:(NSString *)reason
                              completion:(void (^)(BOOL success, NSError *_Nullable error))completion;

// Local PIN stored in Keychain with kSecAttrAccessibleWhenUnlockedThisDeviceOnly (salted SHA-256 verifier)
- (BOOL)configureLocalPIN:(NSString *)pin error:(NSError *_Nullable *_Nullable)error;
- (BOOL)verifyLocalPIN:(NSString *)pin;
- (BOOL)clearLocalPIN;
- (BOOL)hasLocalPIN;

// Auto-lock lifecycle
- (void)noteAppDidEnterBackground;
- (void)noteUserActivity;
- (BOOL)shouldLockAfterBackgroundInterval:(NSTimeInterval)elapsed;
- (void)lockAppWithReason:(VesperLockReason)reason;
- (void)markUnlocked;

// Authorization list monitor & new-device alert (compares non-secret session hashes)
- (NSArray<VesperAuthSessionRecord *> *)detectNewSessionsFromSnapshot:(NSArray<VesperAuthSessionRecord *> *)currentSessions;
- (void)commitKnownSessions:(NSArray<VesperAuthSessionRecord *> *)sessions;

// QR login confirmation guard
- (BOOL)validateQRAuthURI:(NSString *)rawURI
             userApproved:(BOOL)userApproved
                outReason:(NSString *_Nullable *_Nullable)outReason;

// Telegram MTProto auth error classification & safe recovery guidance (zero secret logging)
+ (VesperAuthErrorAdvice *)classifyTelegramAuthError:(NSString *)rpcErrorText
                                       waitSeconds:(uint32_t)waitSeconds;

// Security note: secret redaction helper for logs
+ (NSString *)redactPotentialSecrets:(NSString *)input;

@end

NS_ASSUME_NONNULL_END

#endif // VESPER_SECURITY_CENTER_H
