//
//  SCTimeIntervalFormatter.m
//  SelfControl
//
//  Created by Sam Stigler on 10/14/14.
//
//

#import "SCTimeIntervalFormatter.h"

@implementation SCTimeIntervalFormatter

- (NSString *)stringForObjectValue:(id)obj {
    NSString* string = @"";
    if ([obj isKindOfClass:[NSNumber class]]) {
        string = [self formatSeconds:[obj doubleValue]];
    }

    return string;
}

- (NSString *)formatSeconds:(NSTimeInterval)seconds {
    static NSDateComponentsFormatter* formatter = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        formatter = [[NSDateComponentsFormatter alloc] init];
        formatter.unitsStyle = NSDateComponentsFormatterUnitsStyleFull;
        formatter.allowedUnits = (NSCalendarUnitDay | NSCalendarUnitHour | NSCalendarUnitMinute);
        formatter.zeroFormattingBehavior = NSDateComponentsFormatterZeroFormattingBehaviorDropAll;
    });

    // round down to whole minutes, matching the slider's minute granularity
    NSTimeInterval wholeMinutes = floor(seconds / 60.0) * 60.0;
    if (wholeMinutes < 60.0) {
        return [self stringIndicatingZeroMinutes];
    }

    NSString* formatted = [formatter stringFromTimeInterval: wholeMinutes];
    if (formatted.length == 0) {
        formatted = [self stringIndicatingZeroMinutes];
    }
    return formatted;
}

- (NSString *)stringIndicatingZeroMinutes {
    NSString* disabledString = [NSString stringWithFormat: @"0 %@ (%@)",
                                NSLocalizedString(@"minutes", @"Plural minutes time string"),
                                NSLocalizedString(@"disabled", "Shows that SelfControl is disabled")];
    return disabledString;
}

@end
