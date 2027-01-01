#import "MGSettingsKit.h"
#import "MGPlatform.h"
#import "MGSession.h"

static NSString *MGBlockL(NSString *en, NSString *ru) {
    NSString *code = [MGPlatform preferredLanguageCode];
    return [code hasPrefix:@"ru"] ? ru : en;
}

@interface MGBlockedPeersViewController : MGSetBaseViewController
@end

@interface MGBlockedPeersViewController () <UIAlertViewDelegate> {
    NSMutableArray *_blockedPeers;
    BOOL _loading;
    BOOL _resolving;
}
@end

@implementation MGBlockedPeersViewController

- (id)init {
    self = [super init];
    if (self) {
        _blockedPeers = [[NSMutableArray alloc] init];
        self.navTitle = MGBlockL(@"Blocked Users", @"Заблокированные");
    }
    return self;
}

- (void)dealloc {
    [_blockedPeers release];
    [super dealloc];
}

- (void)viewDidLoad {
    self.navTitle = MGBlockL(@"Blocked Users", @"Заблокированные");
    [super viewDidLoad];
    [self setRightButtonIcon:MGIconNavAdd target:self action:@selector(onAddTap)];
    [self loadBlockedPeers];
}

- (void)onLanguageChanged {
    self.navTitle = MGBlockL(@"Blocked Users", @"Заблокированные");
    [super onLanguageChanged];
}

- (void)loadBlockedPeers {
    _loading = YES;
    [self reloadList];
    [[MGSession shared] loadBlockedPeersWithCompletion:^(NSArray *peers, NSString *error) {
        _loading = NO;
        if (error) {
            [self showError:error title:MGBlockL(@"Blocked Users", @"Заблокированные")];
        } else if (peers) {
            [_blockedPeers removeAllObjects];
            [_blockedPeers addObjectsFromArray:peers];
        }
        [self reloadList];
    }];
}

- (void)onAddTap {
    if (_resolving) return;
    [MGPlatform triggerSelectionHaptic];
    UIAlertView *av = [[UIAlertView alloc] initWithTitle:MGBlockL(@"Block User", @"Заблокировать")
                                                 message:MGBlockL(@"Enter @username or t.me link", @"Введите @username или ссылку t.me")
                                                delegate:self
                                       cancelButtonTitle:MGBlockL(@"Cancel", @"Отмена")
                                       otherButtonTitles:MGBlockL(@"Block", @"Заблокировать"), nil];
    if ([av respondsToSelector:@selector(setAlertViewStyle:)]) {
        av.alertViewStyle = UIAlertViewStylePlainTextInput;
        UITextField *tf = [av textFieldAtIndex:0];
        if (tf) {
            tf.placeholder = @"@username";
            tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
            tf.autocorrectionType = UITextAutocorrectionTypeNo;
            tf.keyboardType = UIKeyboardTypeASCIICapable;
        }
    }
    [av show];
    [av release];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (buttonIndex == alertView.cancelButtonIndex) return;
    if (![alertView respondsToSelector:@selector(textFieldAtIndex:)]) return;
    UITextField *tf = [alertView textFieldAtIndex:0];
    NSString *raw = tf.text ? [tf.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
    if (!raw.length) return;

    _resolving = YES;
    [[MGSession shared] resolveTelegramLink:raw completion:^(MGDialogItem *dialog, int32_t targetMsgId, NSString *error) {
        (void)targetMsgId;
        if (error || !dialog || dialog.peerId == 0) {
            _resolving = NO;
            [self showError:(error.length ? error : MGBlockL(@"User not found", @"Пользователь не найден"))
                      title:MGBlockL(@"Block User", @"Заблокировать")];
            return;
        }
        [[MGSession shared] blockPeer:dialog completion:^(NSString *blockErr) {
            _resolving = NO;
            if (blockErr) {
                [self showError:blockErr title:MGBlockL(@"Block Failed", @"Не удалось заблокировать")];
                return;
            }
            [self showToast:MGBlockL(@"User blocked", @"Пользователь заблокирован")];
            [self loadBlockedPeers];
        }];
    }];
}

- (void)confirmUnblockPeer:(MGDialogItem *)peer {
    if (!peer) return;
    NSString *name = peer.title.length ? peer.title : (peer.username.length ? [@"@" stringByAppendingString:peer.username] : [NSString stringWithFormat:@"ID %lld", (long long)peer.peerId]);
    NSString *msg = [NSString stringWithFormat:MGBlockL(@"Unblock %@?", @"Разблокировать %@?"), name];
    __block MGBlockedPeersViewController *weakSelf = self;

    [self showConfirmTitle:MGBlockL(@"Unblock", @"Разблокировать")
                   message:msg
               cancelTitle:MGBlockL(@"Cancel", @"Отмена")
               actionTitle:MGBlockL(@"Unblock", @"Разблокировать")
               destructive:NO
                  onAction:^{
                      MGBlockedPeersViewController *strongSelf = weakSelf;
                      MGDialogItem *target = [peer retain];
                      [[MGSession shared] unblockPeer:target completion:^(NSString *error) {
                          if (error) {
                              [target release];
                              [strongSelf showError:error title:MGBlockL(@"Unblock Failed", @"Не удалось разблокировать")];
                              return;
                          }
                          [strongSelf->_blockedPeers removeObject:target];
                          [target release];
                          [strongSelf showToast:MGBlockL(@"User unblocked", @"Пользователь разблокирован")];
                          [strongSelf reloadList];
                      }];
                  }];
}

- (void)rebuildSections {
    [super rebuildSections];
    __block MGBlockedPeersViewController *weakSelf = self;

    if (_blockedPeers.count == 0) {
        NSString *footer = MGBlockL(
            @"Blocked users will not be able to send you messages or call you via Telegram. They will not see your online status or profile updates.",
            @"Заблокированные пользователи не смогут отправлять вам сообщения или звонить в Telegram. Они не будут видеть ваш статус в сети и обновления профиля.");
        MGSetSection *emptySec = [MGSetSection sectionWithHeader:nil footer:footer];
        MGSetRow *r = [MGSetRow disclosure:(_loading ? MGBlockL(@"Loading…", @"Загрузка…") : MGBlockL(@"No blocked users", @"Нет заблокированных"))
                                    detail:nil
                                     onTap:nil];
        r.kind = MGSetRowValue;
        r.disabled = YES;
        [emptySec addRow:r];
        [_sections addObject:emptySec];
        return;
    }

    MGSetSection *sec = [MGSetSection sectionWithHeader:MGBlockL(@"Blocked Users", @"Заблокированные")
                                                 footer:MGBlockL(@"Tap a user to unblock them.", @"Нажмите на пользователя, чтобы разблокировать.")];
    for (NSUInteger i = 0; i < _blockedPeers.count; ++i) {
        MGDialogItem *peer = [_blockedPeers objectAtIndex:i];
        NSString *title = peer.title.length
            ? peer.title
            : (peer.username.length ? [@"@" stringByAppendingString:peer.username] : [NSString stringWithFormat:@"User %lld", (long long)peer.peerId]);
        NSString *sub = nil;
        if (peer.username.length > 0) {
            sub = [peer.username hasPrefix:@"@"] ? peer.username : [@"@" stringByAppendingString:peer.username];
        } else if (peer.phone.length > 0) {
            sub = [peer.phone hasPrefix:@"+"] ? peer.phone : [@"+" stringByAppendingString:peer.phone];
        } else {
            sub = [NSString stringWithFormat:@"ID %lld", (long long)peer.peerId];
        }

        MGDialogItem *captured = peer;
        MGSetRow *row = [MGSetRow disclosure:title
                                      detail:MGBlockL(@"Unblock", @"Разбл.")
                                       onTap:^{
                                           [weakSelf confirmUnblockPeer:captured];
                                       }];
        row.kind = MGSetRowValue;
        row.subtitle = sub;
        [sec addRow:row];
    }
    [_sections addObject:sec];
}

@end
