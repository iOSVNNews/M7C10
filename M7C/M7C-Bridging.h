// Bridging header of the M7C3105 Swift module (the code taken from 3105).
// It sees the access gate and the on-device pairing bridge, never WQ Files' internals.
#import "Host/M7CAccess.h"
#import "Host/M7CAirliftBridge.h"
#import "Host/StatusBar.h"
#import "Host/CCBitmapWriter.h"
#import "Host/FastProcessList.h"
#import "Host/ProcessMetricSampler.h"
#import "Host/TraceCapture.h"
#include <os/proc.h>
