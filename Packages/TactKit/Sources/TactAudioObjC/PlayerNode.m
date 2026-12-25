#import "PlayerNode.h"

BOOL TactStartNode(AVAudioPlayerNode *node, AVAudioTime *time) {
    @try {
        [node playAtTime:time];
        return YES;
    } @catch (NSException *exception) {
        return NO;
    }
}
