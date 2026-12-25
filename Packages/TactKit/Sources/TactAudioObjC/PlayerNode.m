#import "PlayerNode.h"

BOOL TactStartNode(AVAudioPlayerNode *node, AVAudioTime *time) {
    @try {
        [node playAtTime:time];
        // True from here on, also when the time is still to come.
        return node.isPlaying;
    } @catch (NSException *exception) {
        return NO;
    }
}
