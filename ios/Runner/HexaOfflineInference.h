#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface HexaOfflineInference : NSObject

- (void)cancel;

- (nullable NSString *)recognizeWithEncoderPath:(NSString *)encoderPath
                                    decoderPath:(NSString *)decoderPath
                                         pixels:(NSMutableData *)pixels
                                         tokens:(NSArray<NSString *> *)tokens
                                          error:(NSError *_Nullable *_Nullable)error
    NS_SWIFT_NAME(recognize(encoderPath:decoderPath:pixels:tokens:));

@end

NS_ASSUME_NONNULL_END
