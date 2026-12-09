//
//  SCConstants.h
//  SelfControl
//
//  Created by Charlie Stigler on 3/31/19.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern OSStatus const AUTH_CANCELLED_STATUS;

// ---------------------------------------------------------------------------
// Distributed notification names. Values come from SCIdentity.h (derived from
// SC_BUNDLE_PREFIX) so this fork never exchanges notifications with an official
// org.eyebeam.* install on the same Mac.
// ---------------------------------------------------------------------------
// Posted only by the root daemon when it changes secured settings; observed by the app/CLI.
extern NSString* const SCSettingsValueChangedNotification;
// Posted by the root daemon to tell the app its configuration changed.
extern NSString* const SCConfigurationChangedDistributedNotification;

@interface SCConstants : NSObject

@property (class, readonly, nonatomic) NSArray<NSString*>* systemSoundNames;
@property (class, readonly, nonatomic) NSDictionary<NSString*, id>* const defaultUserDefaults;

@end

NS_ASSUME_NONNULL_END
