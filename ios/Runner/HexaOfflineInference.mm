#import "HexaOfflineInference.h"

#include <onnxruntime/onnxruntime_cxx_api.h>

#include <algorithm>
#include <array>
#include <exception>
#include <memory>
#include <mutex>
#include <utility>

namespace {
enum class Failure { Cancelled, Image, Incomplete, Inference };

NSString *Code(Failure failure) {
  switch (failure) {
    case Failure::Cancelled: return @"cancelled";
    case Failure::Image: return @"image";
    case Failure::Incomplete: return @"incomplete";
    case Failure::Inference: return @"inference";
  }
  return @"inference";
}

struct ModelSessions {
  Ort::Session encoder;
  Ort::Session decoder;

  ModelSessions(Ort::Env &environment, NSString *encoderPath, NSString *decoderPath,
                const Ort::SessionOptions &options)
      : encoder(environment, encoderPath.fileSystemRepresentation, options),
        decoder(environment, decoderPath.fileSystemRepresentation, options) {}
};
}  // namespace

@interface HexaOfflineSessions ()
- (std::shared_ptr<ModelSessions>)sessionsWithEncoderPath:(NSString *)encoderPath
                                             decoderPath:(NSString *)decoderPath;
@end

@implementation HexaOfflineSessions {
  std::mutex _sessionLock;
  std::shared_ptr<ModelSessions> _sessions;
}

- (std::shared_ptr<ModelSessions>)sessionsWithEncoderPath:(NSString *)encoderPath
                                             decoderPath:(NSString *)decoderPath {
  std::lock_guard<std::mutex> lock(_sessionLock);
  if (!_sessions) {
    static Ort::Env environment(ORT_LOGGING_LEVEL_ERROR, "hexa");
    Ort::SessionOptions options;
    options.SetIntraOpNumThreads(2);
    options.SetInterOpNumThreads(1);
    options.SetLogSeverityLevel(ORT_LOGGING_LEVEL_ERROR);
    _sessions = std::make_shared<ModelSessions>(environment, encoderPath, decoderPath, options);
  }
  return _sessions;
}

- (void)discard {
  std::lock_guard<std::mutex> lock(_sessionLock);
  _sessions.reset();
}
@end

@implementation HexaOfflineInference {
  std::mutex _lock;
  bool _cancelled;
  std::shared_ptr<Ort::RunOptions> _runOptions;
}

- (BOOL)isCancelled {
  std::lock_guard<std::mutex> lock(_lock);
  return _cancelled;
}

- (void)cancel {
  std::lock_guard<std::mutex> lock(_lock);
  _cancelled = true;
  if (_runOptions) {
    try {
      _runOptions->SetTerminate();
    } catch (const Ort::Exception &) {
      // The worker also checks cancellation between model calls.
    }
  }
}

- (nullable NSString *)recognizeWithSessions:(HexaOfflineSessions *)sessions
                                         encoderPath:(NSString *)encoderPath
                                    decoderPath:(NSString *)decoderPath
                                         pixels:(NSMutableData *)pixels
                                         tokens:(NSArray<NSString *> *)tokens
                                          error:(NSError *_Nullable *_Nullable)error {
  Failure failure = Failure::Inference;
  try {
    constexpr size_t pixelCount = 3 * 384 * 384;
    if (pixels.length != pixelCount * sizeof(float)) throw Failure::Image;
    if (tokens.count < 4) throw Failure::Inference;
    auto run = std::make_shared<Ort::RunOptions>();
    {
      std::lock_guard<std::mutex> lock(_lock);
      if (_cancelled) throw Failure::Cancelled;
      _runOptions = run;
    }
    auto models = [sessions sessionsWithEncoderPath:encoderPath decoderPath:decoderPath];
    if ([self isCancelled]) throw Failure::Cancelled;
    auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);

    const std::array<int64_t, 4> imageShape{1, 3, 384, 384};
    auto image = Ort::Value::CreateTensor<float>(
        memory, static_cast<float *>(pixels.mutableBytes), pixelCount,
        imageShape.data(), imageShape.size());
    const char *encoderInputs[] = {"image"};
    const char *encoderOutputs[] = {"cross"};
    auto encoded = models->encoder.Run(*run, encoderInputs, &image, 1, encoderOutputs, 1);
    auto cross = std::move(encoded.front());
    if ([self isCancelled]) throw Failure::Cancelled;

    const std::array<int64_t, 5> emptyShape{12, 1, 4, 0, 48};
    float emptyCache = 0;
    auto past = Ort::Value::CreateTensor<float>(
        memory, &emptyCache, 0, emptyShape.data(), emptyShape.size());
    const std::array<int64_t, 2> tokenShape{1, 1};
    int64_t token = 0;
    const char *decoderInputs[] = {"token", "past", "cross"};
    const char *decoderOutputs[] = {"logits", "present"};
    NSMutableString *candidate = [NSMutableString string];
    for (int step = 0; step < 383; ++step) {
      if ([self isCancelled]) throw Failure::Cancelled;
      std::array<Ort::Value, 3> input{
          Ort::Value::CreateTensor<int64_t>(memory, &token, 1, tokenShape.data(), tokenShape.size()),
          std::move(past), std::move(cross)};
      auto output = models->decoder.Run(*run, decoderInputs, input.data(), input.size(), decoderOutputs, 2);
      if ([self isCancelled]) throw Failure::Cancelled;
      auto logits = output[0].GetTensorTypeAndShapeInfo();
      if (logits.GetElementType() != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT ||
          logits.GetElementCount() != tokens.count) {
        throw Failure::Inference;
      }
      const float *scores = output[0].GetTensorData<float>();
      token = std::max_element(scores, scores + tokens.count) - scores;
      if (token == 2) return candidate;
      if (token < 4) throw Failure::Incomplete;
      [candidate appendString:tokens[static_cast<NSUInteger>(token)]];
      if (candidate.length > 405) throw Failure::Incomplete;
      past = std::move(output[1]);
      cross = std::move(input[2]);
    }
    throw Failure::Incomplete;
  } catch (Failure reason) {
    failure = reason;
  } catch (const std::exception &) {
    if ([self isCancelled]) failure = Failure::Cancelled;
  }
  if (error) {
    *error = [NSError errorWithDomain:@"hexa.offline_structure" code:1 userInfo:@{@"reason": Code(failure)}];
  }
  return nil;
}

@end
