#import <AVFAudio/AVFAudio.h>

NS_ASSUME_NONNULL_BEGIN

/// Starts a node at a time, like its own `play(at:)`. False when it doesn't play.
///
/// It can't when its engine has stopped, as it does by itself when the output device goes away, and no check
/// beforehand is early enough for that. AVFAudio then does nothing and says nothing (macOS 27), or raises an
/// exception, which Swift can't catch and which ends the app when it happens on a queue. So this one call is
/// made in Objective-C.
BOOL TactStartNode(AVAudioPlayerNode *node, AVAudioTime *time) NS_SWIFT_NAME(startNode(_:at:));

NS_ASSUME_NONNULL_END
