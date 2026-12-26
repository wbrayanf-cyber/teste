// GPL-3.0-or-later
#import "WQExternalLogin.h"
#import "WQExternalOnlineBridge.h"

static UIColor *loginRed(void) { return [UIColor colorWithRed:1 green:0.12 blue:0.19 alpha:1]; }
static UILabel *loginLabel(NSString *text, CGFloat size, UIFontWeight weight, UIColor *color) {
    UILabel *label = [UILabel new]; label.text = text; label.textColor = color;
    UIFont *base = [UIFont systemFontOfSize:size weight:weight];
    UIFontDescriptor *rounded = [base.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
    label.font = rounded ? [UIFont fontWithDescriptor:rounded size:size] : base;
    label.textAlignment = NSTextAlignmentCenter; label.numberOfLines = 0;
    return label;
}

@interface WQExternalLogin () <UITextFieldDelegate>
@end
@implementation WQExternalLogin {
    UITextField *_field;
    UIButton *_enter;
    UILabel *_status;
    UIActivityIndicatorView *_spinner;
    BOOL _trying, _automaticAttempt;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = UIColor.blackColor; self.view.tintColor = loginRed();
    self.modalInPresentation = YES;
    UIImageView *brand = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"ExternalFileIcon"] ?: [UIImage systemImageNamed:@"lock.shield.fill"]];
    brand.tintColor = loginRed(); brand.contentMode = UIViewContentModeScaleAspectFit;
    brand.layer.cornerRadius = 22; brand.clipsToBounds = YES;
    [brand.widthAnchor constraintEqualToConstant:100].active = YES;
    [brand.heightAnchor constraintEqualToConstant:100].active = YES;
    UILabel *title = loginLabel(@"External iOS", 28, UIFontWeightHeavy, UIColor.whiteColor);
    UILabel *subtitle = loginLabel(@"WQ Files", 12, UIFontWeightSemibold, [UIColor colorWithWhite:0.65 alpha:1]);
    _field = [UITextField new]; _field.placeholder = @"Digite sua chave";
    _field.backgroundColor = [UIColor colorWithWhite:0.085 alpha:1];
    _field.textColor = UIColor.whiteColor; _field.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    _field.tintColor = loginRed(); _field.layer.cornerRadius = 12;
    _field.textAlignment = NSTextAlignmentCenter; _field.secureTextEntry = YES;
    _field.autocorrectionType = UITextAutocorrectionTypeNo; _field.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _field.returnKeyType = UIReturnKeyGo; _field.delegate = self;
    _field.accessibilityIdentifier = @"external.login.key";
    _field.text = WQExternalOnlineService().storedKey;
    [_field.heightAnchor constraintEqualToConstant:47].active = YES;
    UIButton *reveal = [UIButton buttonWithType:UIButtonTypeSystem];
    [reveal setImage:[UIImage systemImageNamed:@"eye"] forState:UIControlStateNormal];
    reveal.tintColor = [UIColor colorWithWhite:0.7 alpha:1]; reveal.frame = CGRectMake(0,0,44,44);
    reveal.accessibilityLabel = @"Mostrar ou ocultar chave";
    [reveal addTarget:self action:@selector(toggleKey:) forControlEvents:UIControlEventTouchUpInside];
    _field.rightView = reveal; _field.rightViewMode = UITextFieldViewModeAlways;
    _field.leftView = [[UIView alloc] initWithFrame:CGRectMake(0,0,44,44)]; _field.leftViewMode = UITextFieldViewModeAlways;
    UIButtonConfiguration *config = [UIButtonConfiguration filledButtonConfiguration];
    config.title = @"Entrar"; config.baseBackgroundColor = loginRed(); config.baseForegroundColor = UIColor.whiteColor;
    config.cornerStyle = UIButtonConfigurationCornerStyleMedium;
    _enter = [UIButton buttonWithConfiguration:config primaryAction:nil]; _enter.accessibilityIdentifier = @"external.login.enter";
    [_enter addTarget:self action:@selector(enter) forControlEvents:UIControlEventTouchUpInside];
    [_enter.heightAnchor constraintEqualToConstant:43].active = YES;
    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _spinner.color = loginRed(); _spinner.hidesWhenStopped = YES;
    _status = loginLabel(WQExternalOnlineService().message ?: @"", 13, UIFontWeightSemibold, loginRed());
    UIButton *access = [UIButton buttonWithType:UIButtonTypeSystem];
    [access setTitle:@"Adquirir acesso" forState:UIControlStateNormal];
    access.tintColor = UIColor.systemGreenColor; access.titleLabel.font = [UIFont systemFontOfSize:13 weight:UIFontWeightSemibold];
    [access addTarget:self action:@selector(acquire) forControlEvents:UIControlEventTouchUpInside];
    UIStackView *form = [[UIStackView alloc] initWithArrangedSubviews:@[ _field, _enter, _spinner, _status, access ]];
    form.axis = UILayoutConstraintAxisVertical; form.spacing = 10; form.translatesAutoresizingMaskIntoConstraints = NO;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[ brand, title, subtitle, form ]];
    stack.axis = UILayoutConstraintAxisVertical; stack.alignment = UIStackViewAlignmentCenter; stack.spacing = 9;
    stack.translatesAutoresizingMaskIntoConstraints = NO; [stack setCustomSpacing:27 afterView:subtitle];
    UIScrollView *scroll = [UIScrollView new]; scroll.translatesAutoresizingMaskIntoConstraints = NO; scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
    UIView *content = [UIView new]; content.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll]; [scroll addSubview:content]; [content addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *formWidth = [form.widthAnchor constraintEqualToConstant:310]; formWidth.priority = 900;
    NSLayoutConstraint *height = [content.heightAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.heightAnchor]; height.priority = 250;
    NSLayoutConstraint *center = [stack.centerYAnchor constraintEqualToAnchor:content.centerYAnchor]; center.priority = 750;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor], [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor], [scroll.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor],
        [content.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor],
        [content.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor],
        [content.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor],
        [content.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
        [content.heightAnchor constraintGreaterThanOrEqualToAnchor:scroll.frameLayoutGuide.heightAnchor],
        [stack.topAnchor constraintGreaterThanOrEqualToAnchor:content.topAnchor constant:20],
        [stack.bottomAnchor constraintLessThanOrEqualToAnchor:content.bottomAnchor constant:-20],
        [stack.leadingAnchor constraintEqualToAnchor:content.leadingAnchor constant:14],
        [stack.trailingAnchor constraintEqualToAnchor:content.trailingAnchor constant:-14],
        [form.widthAnchor constraintLessThanOrEqualToAnchor:stack.widthAnchor], formWidth, center, height
    ]];
    if (!WQExternalOnlineService()) { _status.text = @"Serviço de login ausente nesta compilação."; _enter.enabled = NO; }
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!_automaticAttempt && WQExternalOnlineService().authorized) { if (self.onAuthorized) self.onAuthorized(); return; }
    if (!_automaticAttempt && _field.text.length && WQExternalOnlineService().message.length == 0) {
        _automaticAttempt = YES; [self enter];
    }
}
- (void)toggleKey:(UIButton *)sender {
    _field.secureTextEntry = !_field.secureTextEntry;
    [sender setImage:[UIImage systemImageNamed:_field.secureTextEntry ? @"eye" : @"eye.slash"] forState:UIControlStateNormal];
}
- (BOOL)textFieldShouldReturn:(UITextField *)textField { (void)textField; [self enter]; return YES; }
- (void)enter {
    if (_trying || !WQExternalOnlineService()) return;
    _trying = YES; _enter.enabled = NO; [_spinner startAnimating]; [_field resignFirstResponder]; _status.text = @"";
    __weak typeof(self) weakSelf = self;
    [WQExternalOnlineService() loginWithKey:_field.text ?: @"" completion:^(BOOL ok, NSString *message) {
        typeof(self) selfRef = weakSelf; if (!selfRef) return;
        selfRef->_trying = NO; selfRef->_enter.enabled = YES; [selfRef->_spinner stopAnimating];
        selfRef->_status.text = message;
        if (ok && selfRef.onAuthorized) selfRef.onAuthorized();
    }];
}
- (void)acquire {
    NSURL *url = [NSURL URLWithString:@"https://wa.me/5521979011092"];
    [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
}
@end
