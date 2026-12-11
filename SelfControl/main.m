//
//  main.m
//  SelfControl
//
//  Created by Charlie Stigler on 1/28/09.
//  Copyright Harvard-Westlake Student 2009. All rights reserved.
//
#import <Cocoa/Cocoa.h>
#import "Heimdall-Swift.h"

int main(int argc, char *argv[])
{
  // README screenshots (only with -HDScreenshots <dir>, see HDScreenshots.swift); never reaches the helper
  @autoreleasepool {
    if ([HDScreenshots runIfRequested]) return 0;
  }
  return NSApplicationMain(argc,  (const char **) argv);
}
