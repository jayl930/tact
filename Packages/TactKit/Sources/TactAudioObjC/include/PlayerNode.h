#import <AVFAudio/AVFAudio.h>

NS_ASSUME_NONNULL_BEGIN

/// Starts a node at a time, like its own `play(at:)`. False when it can't.
///
/// AVFAudio raises an exception then: when the engine has stopped, as it does by itself when the output
/// device goes away, and when the device doesn't run yet. No check beforehand is early enough, Swift can't
/// catch it, and on a queue it ends the app. So this one call is made in Objective-C.
BOOL TactStartNode(AVAudioPlayerNode *node, AVAudioTime *time) NS_SWIFT_NAME(startNode(_:at:));

NS_ASSUME_NONNULL_END
