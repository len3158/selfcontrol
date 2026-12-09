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
// Fork identity — distributed notification names.
// These MUST differ from the official SelfControl (org.eyebeam.*) so that this
// fork and an official install on the same Mac can never exchange settings
// notifications. Change them together with the bundle identifiers when the
// project's identity changes (see Config/Base.xcconfig).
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
