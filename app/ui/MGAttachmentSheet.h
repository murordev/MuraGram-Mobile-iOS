#import <UIKit/UIKit.h>

@class MGDialogItem;

typedef enum {
    MGAttachmentOptionGallery = 0,
    MGAttachmentOptionFile,
    MGAttachmentOptionCamera,
    MGAttachmentOptionContact
} MGAttachmentOption;

typedef enum {
    MGAttachmentTabGallery = 0,
    MGAttachmentTabFile,
    MGAttachmentTabContact
} MGAttachmentTab;

@interface MGAttachmentSheet : UIView

@property (nonatomic, copy) void (^onPickImage)(UIImage *image, NSString *caption);
@property (nonatomic, copy) void (^onPickVideoPath)(NSString *path, NSString *caption);
@property (nonatomic, copy) void (^onPickFilePath)(NSString *path, BOOL asRawFile, NSString *caption);
@property (nonatomic, copy) void (^onPickSystemFiles)(void);
@property (nonatomic, copy) void (^onPickRawMedia)(void);
@property (nonatomic, copy) void (^onPickCamera)(void);
@property (nonatomic, copy) void (^onPickSystemLibrary)(void);
@property (nonatomic, copy) void (^onPickContact)(MGDialogItem *contact, NSString *caption);

+ (MGAttachmentSheet *)presentInView:(UIView *)host
                           hasCamera:(BOOL)hasCamera
                            contacts:(NSArray *)contacts;

+ (void)presentInView:(UIView *)host
           hasCamera:(BOOL)hasCamera
          completion:(void (^)(MGAttachmentOption option))completion;

- (void)dismiss;

@end
