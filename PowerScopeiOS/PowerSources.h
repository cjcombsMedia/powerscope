// IOPowerSources is exported by IOKit on iOS (IOKit.tbd) but its header isn't in the iOS SDK.
// These are the same declarations as macOS's <IOKit/ps/IOPowerSources.h>.
#include <CoreFoundation/CoreFoundation.h>

CFTypeRef IOPSCopyPowerSourcesInfo(void);
CFArrayRef IOPSCopyPowerSourcesList(CFTypeRef blob);
CFDictionaryRef IOPSGetPowerSourceDescription(CFTypeRef blob, CFTypeRef ps);
CFDictionaryRef IOPSCopyExternalPowerAdapterDetails(void);
