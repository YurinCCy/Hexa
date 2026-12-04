#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface HexaOfflineSessions : NSObject
- (void)discard;
@end

@interface HexaOfflineInference : NSObject

- (void)cancel;

- (nullable NSString *)recognizeWithSessions:(HexaOfflineSessions *)sessions
                                         encoderPath:(NSString *)encoderPath
                                    decoderPath:(NSString *)decoderPath
                                         pixels:(NSMutableData *)pixels
                                         tokens:(NSArray<NSString *> *)tokens
                                          error:(NSError *_Nullable *_Nullable)error
    NS_SWIFT_NAME(recognize(sessions:encoderPath:decoderPath:pixels:tokens:));

@end

NS_ASSUME_NONNULL_END
