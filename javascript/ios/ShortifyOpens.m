#import <React/RCTBridgeModule.h>
#import <CommonCrypto/CommonDigest.h>

@interface ShortifyOpens : NSObject <RCTBridgeModule>
@end

@implementation ShortifyOpens

RCT_EXPORT_MODULE()
+ (BOOL)requiresMainQueueSetup { return NO; }

- (NSDictionary *)constantsToExport
{
  return @{ @"appVersion": [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"",
            @"osMajor": @(NSProcessInfo.processInfo.operatingSystemVersion.majorVersion) };
}

RCT_EXPORT_METHOD(randomUUID:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject)
{
  resolve(NSUUID.UUID.UUIDString.lowercaseString);
}

- (NSURL *)location:(NSString *)key error:(NSError **)error
{
  NSFileManager *files = NSFileManager.defaultManager;
  NSURL *base = [files URLForDirectory:NSApplicationSupportDirectory inDomain:NSUserDomainMask
                     appropriateForURL:nil create:YES error:error];
  if (!base) return nil;
  NSURL *directory = [base URLByAppendingPathComponent:@"ShortifyAnalytics" isDirectory:YES];
  if (![files createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:error] ||
      ![directory setResourceValue:@YES forKey:NSURLIsExcludedFromBackupKey error:error]) return nil;
  NSData *input = [key dataUsingEncoding:NSUTF8StringEncoding];
  unsigned char digest[CC_SHA256_DIGEST_LENGTH];
  CC_SHA256(input.bytes, (CC_LONG)input.length, digest);
  NSMutableString *name = [NSMutableString string];
  for (NSUInteger i = 0; i < sizeof(digest); i++) [name appendFormat:@"%02x", digest[i]];
  return [directory URLByAppendingPathComponent:name];
}

RCT_EXPORT_METHOD(read:(NSString *)key resolve:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject)
{
  NSError *error = nil;
  NSURL *url = [self location:key error:&error];
  NSString *data = url ? [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:&error] : nil;
  if (data || (url && [error.domain isEqualToString:NSCocoaErrorDomain] && error.code == NSFileReadNoSuchFileError)) {
    resolve(data);
  } else {
    reject(@"storage", @"Could not read app analytics", nil);
  }
}

RCT_EXPORT_METHOD(replace:(NSString *)key value:(NSString *)value
                  resolve:(RCTPromiseResolveBlock)resolve reject:(RCTPromiseRejectBlock)reject)
{
  NSError *error = nil;
  NSURL *url = [self location:key error:&error];
  BOOL saved = url && (value ? [value writeToURL:url atomically:YES encoding:NSUTF8StringEncoding error:&error]
                            : [NSFileManager.defaultManager removeItemAtURL:url error:&error]);
  if (saved || (!value && url && [error.domain isEqualToString:NSCocoaErrorDomain] && error.code == NSFileNoSuchFileError)) {
    resolve(nil);
  } else {
    reject(@"storage", @"Could not save app analytics", nil);
  }
}
@end
