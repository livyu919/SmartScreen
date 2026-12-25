#pragma once
#import <UIKit/UIKit.h>
@class VNRecognizedText;

// The line and its character boundaries are created on the existing Vision queue.
@interface SS17ScanLine : NSObject
@property(nonatomic,copy,readonly) NSString *text;
@property(nonatomic,readonly) CGRect box;  // normalized, top left origin
+ (instancetype)webLine:(NSArray *)row;
+ (instancetype)lineForCandidate:(VNRecognizedText *)candidate box:(CGRect)box;
@end

typedef NS_ENUM(NSInteger, SS17TextCommand) {
    SS17TextCopy, SS17TextAll, SS17TextTranslate,
    SS17TextEncyclopedia, SS17TextWeb, SS17TextAI, SS17TextSileoTranslate
};

@interface SS17ScanSelection : UIView
@property(nonatomic,copy) void (^onCommand)(SS17TextCommand command, NSString *selection, UIButton *button);
@property(nonatomic,copy) void (^selectionSettled)(NSString *text);
@property(nonatomic,copy) void (^dragCommitted)(NSString *text);
@property(nonatomic,copy) void (^selectionInterrupted)(void);
@property(nonatomic) BOOL allowsTranslation;
@property(nonatomic,weak) UIView *edgeAccessory;
- (NSString *)selectedText;
- (instancetype)initWithFrame:(CGRect)frame screenshot:(UIImage *)image rows:(NSArray<SS17ScanLine *> *)rows;
- (void)clearSelection;
@end
