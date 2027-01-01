#import "MGSettingsKit.h"
#import "MGAvatarView.h"
#import "MGPlatform.h"
#import "MGSession.h"
#import "MGTheme.h"

@interface MGEditProfileViewController : MGSetBaseViewController
@end

enum {
    kMGEditFieldFirstName = 1,
    kMGEditFieldLastName  = 2,
    kMGEditFieldBio       = 3,
    kMGEditFieldUsername  = 4
};

@interface MGEditProfileViewController () <UIAlertViewDelegate, UINavigationControllerDelegate, UIImagePickerControllerDelegate> {
    NSString *_firstName;
    NSString *_lastName;
    NSString *_bio;
    NSString *_username;
    NSString *_originalUsername;
    NSString *_usernameStatus;
    BOOL _usernameStatusIsError;
    BOOL _saving;
    NSInteger _activeFieldTag;
    NSInteger _usernameCheckSeq;
    MGAvatarView *_avatarView;
    UIImageView *_photoOverlay;
    UIImage *_pickedPhoto;
}
@end

@implementation MGEditProfileViewController

- (id)init {
    self = [super init];
    if (self) {
        self.navTitle = MGSetLoc(@"Edit Profile", @"Изменить профиль");
        self.showBackButton = YES;
        _firstName = [@"" copy];
        _lastName = [@"" copy];
        _bio = [@"" copy];
        _username = [@"" copy];
        _originalUsername = [@"" copy];
    }
    return self;
}

- (void)dealloc {
    [_firstName release];
    [_lastName release];
    [_bio release];
    [_username release];
    [_originalUsername release];
    [_usernameStatus release];
    [_avatarView release];
    [_photoOverlay release];
    [_pickedPhoto release];
    [super dealloc];
}

- (void)viewDidLoad {
    [self loadInitialProfile];
    [super viewDidLoad];
    [self updateDoneButton];
    [self fetchRemoteBio];
}

- (void)loadInitialProfile {
    MGSession *s = [MGSession shared];
    NSString *display = [s selfDisplayName];
    NSString *fn = @"";
    NSString *ln = @"";
    if (display.length && ![display isEqualToString:@"MuraGram"]) {
        NSRange sp = [display rangeOfString:@" "];
        if (sp.location != NSNotFound) {
            fn = [display substringToIndex:sp.location];
            ln = [[display substringFromIndex:sp.location + 1] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        } else {
            fn = display;
        }
    }
    [_firstName release];
    _firstName = [fn copy];
    [_lastName release];
    _lastName = [ln copy];

    NSString *uname = [s selfUsername];
    if (!uname) uname = @"";
    [_username release];
    _username = [uname copy];
    [_originalUsername release];
    _originalUsername = [uname copy];
}

- (void)fetchRemoteBio {
    MGSession *s = [MGSession shared];
    if (![s isAuthorized]) return;
    MGDialogItem *selfDialog = [s peerDialogForId:[s selfUserId]
                                         peerType:0
                                    fallbackTitle:[s selfDisplayName]];
    if (!selfDialog) return;

    [s loadFullInfoForDialog:selfDialog completion:^(MGPeerFullInfo *info, NSString *error) {
        if (error || !info) return;
        NSString *b = info.bio ? info.bio : @"";
        [_bio release];
        _bio = [b copy];
        if (self.isViewLoaded) {
            [self rebuildSections];
            [_tableView reloadData];
        }
    }];
}

- (void)updateDoneButton {
    NSString *title = _saving ? MGSetLoc(@"Saving...", @"Сохранение...") : MGSetLoc(@"Done", @"Готово");
    [self setRightButtonTitle:title target:self action:@selector(onDoneTap)];
    _rightButton.enabled = !_saving;
}

- (UIView *)buildTableHeaderViewForWidth:(CGFloat)w {
    CGFloat avatarSz = 88.0f;
    CGFloat headerH = 148.0f;
    UIView *container = [[[UIView alloc] initWithFrame:CGRectMake(0.0f, 0.0f, w, headerH)] autorelease];
    container.backgroundColor = [MGTheme current].groupedBackgroundColor;

    CGFloat ax = floorf((w - avatarSz) * 0.5f);
    CGFloat ay = 18.0f;

    if (!_avatarView) {
        _avatarView = [[MGAvatarView alloc] initWithFrame:CGRectMake(ax, ay, avatarSz, avatarSz)];
    } else {
        [_avatarView removeFromSuperview];
        _avatarView.frame = CGRectMake(ax, ay, avatarSz, avatarSz);
    }
    MGSession *s = [MGSession shared];
    [_avatarView configureWithPeerId:[s selfUserId]
                               title:[self composedDisplayName]
                              online:NO
                            hasStory:NO];
    [container addSubview:_avatarView];

    if (!_photoOverlay) {
        _photoOverlay = [[UIImageView alloc] initWithFrame:CGRectMake(ax, ay, avatarSz, avatarSz)];
        _photoOverlay.contentMode = UIViewContentModeScaleAspectFill;
        _photoOverlay.layer.cornerRadius = avatarSz * 0.5f;
        _photoOverlay.layer.masksToBounds = YES;
        _photoOverlay.userInteractionEnabled = NO;
    } else {
        [_photoOverlay removeFromSuperview];
        _photoOverlay.frame = CGRectMake(ax, ay, avatarSz, avatarSz);
    }
    _photoOverlay.image = _pickedPhoto;
    _photoOverlay.hidden = (_pickedPhoto == nil);
    [container addSubview:_photoOverlay];

    UIButton *avatarTap = [UIButton buttonWithType:UIButtonTypeCustom];
    avatarTap.frame = CGRectMake(ax, ay, avatarSz, avatarSz);
    [avatarTap addTarget:self action:@selector(onChangePhotoTap) forControlEvents:UIControlEventTouchUpInside];
    [container addSubview:avatarTap];

    UIButton *changeBtn = [UIButton buttonWithType:UIButtonTypeCustom];
    changeBtn.frame = CGRectMake(16.0f, ay + avatarSz + 8.0f, MAX(120.0f, w - 32.0f), 28.0f);
    [changeBtn setTitle:MGSetLoc(@"Change Photo", @"Изменить фото") forState:UIControlStateNormal];
    [changeBtn setTitleColor:[MGTheme current].accentColor forState:UIControlStateNormal];
    [changeBtn setTitleColor:[[MGTheme current].accentColor colorWithAlphaComponent:0.45f] forState:UIControlStateHighlighted];
    changeBtn.titleLabel.font = [MGPlatform systemFontOfSize:15.5f bold:NO];
    [changeBtn addTarget:self action:@selector(onChangePhotoTap) forControlEvents:UIControlEventTouchUpInside];
    [container addSubview:changeBtn];

    return container;
}

- (NSString *)composedDisplayName {
    NSString *fn = _firstName ? _firstName : @"";
    NSString *ln = _lastName ? _lastName : @"";
    if (fn.length && ln.length) return [NSString stringWithFormat:@"%@ %@", fn, ln];
    if (fn.length) return fn;
    if (ln.length) return ln;
    return [[MGSession shared] selfDisplayName];
}

- (void)rebuildSections {
    [_sections removeAllObjects];
    __block MGEditProfileViewController *weakSelf = self;

    /* 1. Name */
    MGSetSection *nameSec = [MGSetSection sectionWithHeader:MGSetLoc(@"Name", @"Имя")
                                                     footer:nil];
    MGSetRow *fnRow = [MGSetRow disclosure:MGSetLoc(@"First Name", @"Имя")
                                    detail:(_firstName.length ? _firstName : MGSetLoc(@"Required", @"Обязательно"))
                                     onTap:^{
        [weakSelf presentTextEditorForTag:kMGEditFieldFirstName
                                    title:MGSetLoc(@"First Name", @"Имя")
                                  message:nil
                                    value:weakSelf->_firstName
                              placeholder:MGSetLoc(@"First Name", @"Имя")];
    }];
    [nameSec addRow:fnRow];

    MGSetRow *lnRow = [MGSetRow disclosure:MGSetLoc(@"Last Name", @"Фамилия")
                                    detail:(_lastName.length ? _lastName : MGSetLoc(@"Optional", @"Необязательно"))
                                     onTap:^{
        [weakSelf presentTextEditorForTag:kMGEditFieldLastName
                                    title:MGSetLoc(@"Last Name", @"Фамилия")
                                  message:nil
                                    value:weakSelf->_lastName
                              placeholder:MGSetLoc(@"Last Name", @"Фамилия")];
    }];
    [nameSec addRow:lnRow];
    [_sections addObject:nameSec];

    /* 2. Bio */
    MGSetSection *bioSec = [MGSetSection sectionWithHeader:MGSetLoc(@"Bio", @"О себе")
                                                    footer:MGSetLoc(@"Any details such as age, occupation or city.",
                                                                    @"Любые подробности о себе: возраст, работа или город.")];
    NSString *bioPreview = _bio.length ? _bio : MGSetLoc(@"Add a few words about yourself", @"Расскажите немного о себе");
    MGSetRow *bioRow = [MGSetRow disclosure:MGSetLoc(@"Bio", @"О себе")
                                     detail:bioPreview
                                      onTap:^{
        [weakSelf presentTextEditorForTag:kMGEditFieldBio
                                    title:MGSetLoc(@"Bio", @"О себе")
                                  message:MGSetLoc(@"Maximum 70 characters.", @"Не более 70 символов.")
                                    value:weakSelf->_bio
                              placeholder:MGSetLoc(@"Bio", @"О себе")];
    }];
    [bioSec addRow:bioRow];
    [_sections addObject:bioSec];

    /* 3. Username */
    NSString *unameFooter = _usernameStatus.length
        ? _usernameStatus
        : MGSetLoc(@"You can choose a public username on Telegram.",
                   @"Вы можете выбрать публичное имя пользователя в Telegram.");
    MGSetSection *unameSec = [MGSetSection sectionWithHeader:MGSetLoc(@"Username", @"Имя пользователя")
                                                      footer:unameFooter];
    NSString *unameDetail = _username.length
        ? [NSString stringWithFormat:@"@%@", _username]
        : MGSetLoc(@"None", @"Не задано");
    MGSetRow *unameRow = [MGSetRow disclosure:MGSetLoc(@"Username", @"Имя пользователя")
                                       detail:unameDetail
                                        onTap:^{
        [weakSelf presentTextEditorForTag:kMGEditFieldUsername
                                    title:MGSetLoc(@"Username", @"Имя пользователя")
                                  message:MGSetLoc(@"Use a–z, 0–9 and underscores (5–32 chars).",
                                                   @"Только a–z, 0–9 и «_» (5–32 символа).")
                                    value:weakSelf->_username
                              placeholder:@"username"];
    }];
    [unameSec addRow:unameRow];
    [_sections addObject:unameSec];

    /* 4. Log Out */
    MGSetSection *logoutSec = [MGSetSection sectionWithHeader:nil footer:nil];
    MGSetRow *logoutRow = [MGSetRow action:MGSetLoc(@"Log Out", @"Выйти")
                               destructive:YES
                                     onTap:^{
        [weakSelf showConfirmTitle:MGSetLoc(@"Log Out", @"Выйти")
                           message:MGSetLoc(@"Are you sure you want to log out?",
                                            @"Вы уверены, что хотите выйти из аккаунта?")
                       cancelTitle:MGSetLoc(@"Cancel", @"Отмена")
                       actionTitle:MGSetLoc(@"Log Out", @"Выйти")
                       destructive:YES
                          onAction:^{
            [[MGSession shared] logout];
        }];
    }];
    [logoutSec addRow:logoutRow];
    [_sections addObject:logoutSec];
}

#pragma mark - Text Editor (UIAlertView for crisp iOS 5.1–10 keyboard handling)

- (void)presentTextEditorForTag:(NSInteger)tag
                          title:(NSString *)title
                        message:(NSString *)message
                          value:(NSString *)value
                    placeholder:(NSString *)placeholder {
    _activeFieldTag = tag;
    UIAlertView *alert = [[UIAlertView alloc] initWithTitle:title
                                                    message:message
                                                   delegate:self
                                          cancelButtonTitle:MGSetLoc(@"Cancel", @"Отмена")
                                          otherButtonTitles:MGSetLoc(@"OK", @"OK"), nil];
    alert.alertViewStyle = UIAlertViewStylePlainTextInput;
    UITextField *tf = [alert textFieldAtIndex:0];
    tf.text = value ? value : @"";
    tf.placeholder = placeholder;
    tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    if (tag == kMGEditFieldUsername) {
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
        tf.keyboardType = UIKeyboardTypeASCIICapable;
    } else if (tag == kMGEditFieldBio) {
        tf.autocapitalizationType = UITextAutocapitalizationTypeSentences;
    } else {
        tf.autocapitalizationType = UITextAutocapitalizationTypeWords;
    }
    [MGPlatform applyDarkKeyboard:[MGTheme current].isDark toTextField:tf];
    [alert show];
    [alert release];
}

- (void)alertView:(UIAlertView *)alertView clickedButtonAtIndex:(NSInteger)buttonIndex {
    if (buttonIndex == alertView.cancelButtonIndex) {
        _activeFieldTag = 0;
        return;
    }
    UITextField *tf = [alertView textFieldAtIndex:0];
    NSString *raw = tf.text ? tf.text : @"";
    NSString *trimmed = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

    if (_activeFieldTag == kMGEditFieldFirstName) {
        [_firstName release];
        _firstName = [trimmed copy];
        if (_avatarView) {
            [_avatarView configureWithPeerId:[[MGSession shared] selfUserId]
                                       title:[self composedDisplayName]
                                      online:NO
                                    hasStory:NO];
        }
    } else if (_activeFieldTag == kMGEditFieldLastName) {
        [_lastName release];
        _lastName = [trimmed copy];
        if (_avatarView) {
            [_avatarView configureWithPeerId:[[MGSession shared] selfUserId]
                                       title:[self composedDisplayName]
                                      online:NO
                                    hasStory:NO];
        }
    } else if (_activeFieldTag == kMGEditFieldBio) {
        NSString *clipped = (trimmed.length > 70) ? [trimmed substringToIndex:70] : trimmed;
        [_bio release];
        _bio = [clipped copy];
    } else if (_activeFieldTag == kMGEditFieldUsername) {
        NSString *clean = trimmed;
        while ([clean hasPrefix:@"@"]) {
            clean = [clean substringFromIndex:1];
        }
        [_username release];
        _username = [clean copy];
        [self checkUsernameLive:clean];
    }

    _activeFieldTag = 0;
    [self rebuildSections];
    [_tableView reloadData];
}

- (void)checkUsernameLive:(NSString *)username {
    _usernameCheckSeq++;
    NSInteger seq = _usernameCheckSeq;

    if (!username.length || [username isEqualToString:_originalUsername]) {
        [_usernameStatus release];
        _usernameStatus = nil;
        _usernameStatusIsError = NO;
        return;
    }

    if (username.length < 5 || username.length > 32) {
        [_usernameStatus release];
        _usernameStatus = [MGSetLoc(@"Username must be 5–32 characters long.",
                                    @"Имя пользователя должно содержать 5–32 символа.") copy];
        _usernameStatusIsError = YES;
        return;
    }

    [_usernameStatus release];
    _usernameStatus = [MGSetLoc(@"Checking username...", @"Проверка имени пользователя...") copy];
    _usernameStatusIsError = NO;

    [[MGSession shared] checkUsername:username completion:^(BOOL available, NSString *error) {
        if (seq != _usernameCheckSeq) return;
        [_usernameStatus release];
        if (error.length) {
            _usernameStatus = [error copy];
            _usernameStatusIsError = YES;
        } else if (available) {
            _usernameStatus = [[NSString stringWithFormat:MGSetLoc(@"@%@ is available.", @"@%@ свободно."), username] copy];
            _usernameStatusIsError = NO;
        } else {
            _usernameStatus = [[NSString stringWithFormat:MGSetLoc(@"@%@ is already taken.", @"@%@ уже занято."), username] copy];
            _usernameStatusIsError = YES;
        }
        if (self.isViewLoaded) {
            [self rebuildSections];
            [_tableView reloadData];
        }
    }];
}

#pragma mark - Save

- (void)onDoneTap {
    if (_saving) return;

    NSString *fn = _firstName ? [_firstName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : @"";
    if (!fn.length) {
        [self showError:MGSetLoc(@"First name cannot be empty.", @"Имя не может быть пустым.")
                  title:MGSetLoc(@"Invalid Name", @"Некорректное имя")];
        return;
    }

    NSString *ln = _lastName ? _lastName : @"";
    NSString *bio = _bio ? _bio : @"";
    NSString *uname = _username ? _username : @"";
    BOOL usernameChanged = ![uname isEqualToString:(_originalUsername ? _originalUsername : @"")];

    if (usernameChanged && uname.length > 0 && _usernameStatusIsError) {
        [self showError:_usernameStatus
                  title:MGSetLoc(@"Invalid Username", @"Некорректное имя пользователя")];
        return;
    }

    _saving = YES;
    [self updateDoneButton];

    __block MGEditProfileViewController *weakSelf = self;
    void (^finishSave)(void) = ^{
        if (!weakSelf) return;
        MGEditProfileViewController *ss = weakSelf;
        [[MGSession shared] updateProfileFirstName:fn lastName:ln bio:bio completion:^(NSString *error) {
            if (!weakSelf) return;
            if (error.length) {
                ss->_saving = NO;
                [ss updateDoneButton];
                [ss showError:error title:MGSetLoc(@"Update Failed", @"Ошибка сохранения")];
                return;
            }

            if (!usernameChanged) {
                ss->_saving = NO;
                [ss updateDoneButton];
                [ss.navigationController popViewControllerAnimated:YES];
                return;
            }

            [[MGSession shared] updateUsername:uname completion:^(NSString *uerr) {
                if (!weakSelf) return;
                ss->_saving = NO;
                [ss updateDoneButton];
                if (uerr.length) {
                    [ss showError:uerr title:MGSetLoc(@"Username Update Failed", @"Ошибка смены имени")];
                    return;
                }
                [ss->_originalUsername release];
                ss->_originalUsername = [uname copy];
                [ss.navigationController popViewControllerAnimated:YES];
            }];
        }];
    };

    if (_pickedPhoto) {
        NSData *jpeg = UIImageJPEGRepresentation(_pickedPhoto, 0.92f);
        if (jpeg.length > 0) {
            [[MGSession shared] uploadProfilePhotoData:jpeg completion:^(NSString *perr) {
                if (!weakSelf) return;
                if (perr.length) {
                    weakSelf->_saving = NO;
                    [weakSelf updateDoneButton];
                    [weakSelf showError:perr title:MGSetLoc(@"Photo Upload Failed", @"Ошибка загрузки фото")];
                    return;
                }
                [weakSelf->_pickedPhoto release];
                weakSelf->_pickedPhoto = nil;
                finishSave();
            }];
            return;
        }
    }
    finishSave();
}

#pragma mark - Photo Picker

- (void)onChangePhotoTap {
    if (![UIImagePickerController isSourceTypeAvailable:UIImagePickerControllerSourceTypePhotoLibrary]) {
        [self showToast:MGSetLoc(@"Photo library unavailable", @"Медиатека недоступна")];
        return;
    }
    UIImagePickerController *picker = [[UIImagePickerController alloc] init];
    picker.delegate = self;
    picker.allowsEditing = YES;
    picker.sourceType = UIImagePickerControllerSourceTypePhotoLibrary;
    [self presentViewController:picker animated:YES completion:nil];
    [picker release];
}

- (void)imagePickerController:(UIImagePickerController *)picker didFinishPickingMediaWithInfo:(NSDictionary *)info {
    UIImage *img = [info objectForKey:UIImagePickerControllerEditedImage];
    if (!img) img = [info objectForKey:UIImagePickerControllerOriginalImage];
    if (img) {
        [_pickedPhoto release];
        _pickedPhoto = [img retain];
        _photoOverlay.image = _pickedPhoto;
        _photoOverlay.hidden = NO;
        [self showToast:MGSetLoc(@"Tap Done to upload photo", @"Нажмите «Готово» для загрузки фото")];
    }
    [picker dismissViewControllerAnimated:YES completion:nil];
}

- (void)imagePickerControllerDidCancel:(UIImagePickerController *)picker {
    [picker dismissViewControllerAnimated:YES completion:nil];
}

- (void)onLanguageChanged {
    self.navTitle = MGSetLoc(@"Edit Profile", @"Изменить профиль");
    [self updateDoneButton];
    [super onLanguageChanged];
}

@end
