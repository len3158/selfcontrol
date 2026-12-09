//
//  version-header.h
//  SelfControl
//
//  SC_MARKETING_VERSION is injected from the MARKETING_VERSION build setting
//  via GCC_PREPROCESSOR_DEFINITIONS (project level), so every target agrees.
//

#ifndef SC_MARKETING_VERSION
#error "SC_MARKETING_VERSION must be defined by the build settings"
#endif

#define SELFCONTROL_VERSION_STRING @SC_MARKETING_VERSION
