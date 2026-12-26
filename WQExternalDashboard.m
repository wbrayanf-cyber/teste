// SPDX-License-Identifier: GPL-3.0-or-later
#import "WQExternalDashboard.h"
#import "WQExternalStore.h"
#import "WQExternalOnlineBridge.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <ImageIO/ImageIO.h>

static dispatch_queue_t extFileQueue(void) {
    static dispatch_queue_t queue; static dispatch_once_t once;
    dispatch_once(&once, ^{ queue = dispatch_queue_create("wq.external.library", DISPATCH_QUEUE_SERIAL); });
    return queue;
}
static UIColor *extRed(void) { return [UIColor colorWithRed:0.99 green:0.12 blue:0.18 alpha:1]; }
static UIColor *extGray(void) { return [UIColor colorWithWhite:0.64 alpha:1]; }
static UIColor *extBorder(void) { return [UIColor colorWithWhite:0.17 alpha:1]; }
static UIFont *extFont(CGFloat size, UIFontWeight weight) {
    UIFont *base = [UIFont systemFontOfSize:size weight:weight];
    UIFontDescriptor *rounded = [base.fontDescriptor fontDescriptorWithDesign:UIFontDescriptorSystemDesignRounded];
    return rounded ? [UIFont fontWithDescriptor:rounded size:size] : base;
}
static UILabel *extLabel(NSString *text, CGFloat size, UIFontWeight weight, UIColor *color) {
    UILabel *label = [UILabel new];
    label.text = text; label.font = extFont(size, weight); label.textColor = color;
    return label;
}
static UIStackView *extStack(NSArray<UIView *> *views, UILayoutConstraintAxis axis, CGFloat spacing) {
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:views];
    stack.axis = axis; stack.spacing = spacing; stack.translatesAutoresizingMaskIntoConstraints = NO;
    return stack;
}
static UIView *extPanel(void) {
    UIView *view = [UIView new]; view.backgroundColor = UIColor.blackColor;
    view.layer.cornerRadius = 16; view.layer.cornerCurve = kCACornerCurveContinuous;
    view.layer.borderColor = extBorder().CGColor; view.layer.borderWidth = 1;
    view.translatesAutoresizingMaskIntoConstraints = NO;
    return view;
}
static void extPin(UIView *child, UIView *parent, CGFloat inset) {
    child.translatesAutoresizingMaskIntoConstraints = NO;
    [parent addSubview:child];
    NSLayoutConstraint *bottom = [child.bottomAnchor constraintEqualToAnchor:parent.bottomAnchor constant:-inset];
    bottom.priority = 999;
    [NSLayoutConstraint activateConstraints:@[
        [child.leadingAnchor constraintEqualToAnchor:parent.leadingAnchor constant:inset],
        [child.trailingAnchor constraintEqualToAnchor:parent.trailingAnchor constant:-inset],
        [child.topAnchor constraintEqualToAnchor:parent.topAnchor constant:inset],
        bottom,
    ]];
}
static UIButton *extButton(NSString *title, NSString *symbol, BOOL filled, id target, SEL action) {
    UIButtonConfiguration *c = filled ? [UIButtonConfiguration filledButtonConfiguration] : [UIButtonConfiguration plainButtonConfiguration];
    c.title = title; c.image = symbol.length ? [UIImage systemImageNamed:symbol] : nil; c.imagePadding = 6;
    c.baseForegroundColor = filled ? UIColor.whiteColor : extRed();
    if (filled) c.baseBackgroundColor = extRed();
    c.cornerStyle = UIButtonConfigurationCornerStyleMedium;
    c.titleTextAttributesTransformer = ^NSDictionary<NSAttributedStringKey,id> *(NSDictionary<NSAttributedStringKey,id> *attrs) {
        NSMutableDictionary *result = [attrs mutableCopy]; result[NSFontAttributeName] = extFont(13, UIFontWeightBold); return result;
    };
    UIButton *button = [UIButton buttonWithConfiguration:c primaryAction:nil];
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    [button.heightAnchor constraintGreaterThanOrEqualToConstant:44].active = YES;
    return button;
}

@interface WQExternalDashboard () <UITableViewDataSource, UITableViewDelegate, UIDocumentPickerDelegate>
@end

@implementation WQExternalDashboard {
    WQExternalStore *_store;
    UITableView *_table;
    UILabel *_categoryLabel, *_countLabel, *_activeLabel, *_emptyLabel, *_scope, *_expiryLabel;
    UIView *_statusPanel;
    UIActivityIndicatorView *_spinner;
    UIButton *_import, *_refresh, *_browser;
    NSArray<UIButton *> *_tabs;
    NSArray<NSDictionary<NSString *, id> *> *_rows;
    NSUInteger _category, _importCategory;
    BOOL _busy;
    NSCache<NSURL *, UIImage *> *_thumbnails;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = UIColor.blackColor;
    self.view.tintColor = extRed();
    NSURL *docs = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask].firstObject;
    _store = [[WQExternalStore alloc] initWithRoot:[docs URLByAppendingPathComponent:@"WQ External" isDirectory:YES]];
    _rows = @[]; _thumbnails = [NSCache new]; _thumbnails.countLimit = 45;
    _category = 0;
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;

    UILabel *title = extLabel(@"External iOS", 25, UIFontWeightHeavy, UIColor.whiteColor);
    UILabel *subtitle = extLabel(@"WQ Files", 12, UIFontWeightSemibold, extGray());
    UIStackView *brand = extStack(@[title, subtitle], UILayoutConstraintAxisVertical, 2);
    _browser = extButton(@"WQ Files", @"folder", NO, self, @selector(openWQ));
    _browser.accessibilityLabel = @"Abrir explorador original WQ Files";
    UIButton *options = extButton(@"", @"ellipsis.circle", NO, self, @selector(accountOptions));
    options.accessibilityLabel = @"Conta e pasta de projetos locais";
    UIStackView *header = extStack(@[brand, [UIView new], _browser, options], UILayoutConstraintAxisHorizontal, 4);
    header.alignment = UIStackViewAlignmentCenter;

    UILabel *status = extLabel(@"STATUS DO IPHONE", 13, UIFontWeightHeavy, UIColor.whiteColor);
    UIView *os = [self statusCard:@"iOS" value:UIDevice.currentDevice.systemVersion symbol:@"apple.logo" detail:nil];
    UIView *device = [self statusCard:@"Dispositivo" value:UIDevice.currentDevice.model symbol:@"iphone" detail:nil];
    _expiryLabel = extLabel(@"—", 13, UIFontWeightHeavy, UIColor.whiteColor);
    UIView *app = [self statusCard:@"Validade da chave" value:@"—" symbol:@"key.fill" detail:_expiryLabel];
    _activeLabel = extLabel(@"—", 13, UIFontWeightHeavy, UIColor.whiteColor);
    UIView *active = [self statusCard:@"Arquivos ativos" value:@"—" symbol:@"checkmark.circle.fill" detail:_activeLabel];
    UIStackView *statusTop = extStack(@[os, device], UILayoutConstraintAxisHorizontal, 8);
    UIStackView *statusBottom = extStack(@[app, active], UILayoutConstraintAxisHorizontal, 8);
    statusTop.distribution = UIStackViewDistributionFillEqually; statusBottom.distribution = UIStackViewDistributionFillEqually;
    UIStackView *statusStack = extStack(@[status, statusTop, statusBottom], UILayoutConstraintAxisVertical, 8);
    UIView *statusPanel = extPanel(); _statusPanel = statusPanel; statusPanel.layer.borderColor = [extRed() colorWithAlphaComponent:0.46].CGColor;
    extPin(statusStack, statusPanel, 10);

    _categoryLabel = extLabel(@"", 12, UIFontWeightHeavy, UIColor.whiteColor);
    _countLabel = extLabel(@"", 11, UIFontWeightMedium, extGray());
    UIStackView *listHeader = extStack(@[_categoryLabel, [UIView new], _countLabel], UILayoutConstraintAxisHorizontal, 5);
    _import = extButton(@"Adicionar arquivos", @"plus", YES, self, @selector(importFiles));
    _refresh = extButton(@"Atualizar", @"arrow.clockwise", NO, self, @selector(manualRefresh));
    UIStackView *actions = extStack(@[_import, _refresh], UILayoutConstraintAxisHorizontal, 8);
    actions.distribution = UIStackViewDistributionFillProportionally;
    UILabel *scope = extLabel(@"Aplicação em cópias locais • sincronização online", 11, UIFontWeightMedium, extGray());
    scope.numberOfLines = 2; _scope = scope;
    UIStackView *top = extStack(@[header, statusPanel, actions, scope, listHeader], UILayoutConstraintAxisVertical, 10);

    _table = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    _table.backgroundColor = UIColor.blackColor; _table.separatorStyle = UITableViewCellSeparatorStyleNone;
    _table.dataSource = self; _table.delegate = self; _table.showsVerticalScrollIndicator = NO;
    _table.translatesAutoresizingMaskIntoConstraints = NO; _table.rowHeight = 85;
    _table.contentInset = UIEdgeInsetsMake(2, 0, 8, 0);
    _emptyLabel = extLabel(@"Nenhum arquivo disponível.", 13, UIFontWeightMedium, extGray());
    _emptyLabel.numberOfLines = 0; _emptyLabel.textAlignment = NSTextAlignmentCenter;
    _table.backgroundView = _emptyLabel;

    NSMutableArray<UIButton *> *tabs = [NSMutableArray array];
    for (NSUInteger index = 0; index < WQExternalStore.categories.count; index++) {
        UIButtonConfiguration *config = [UIButtonConfiguration plainButtonConfiguration];
        config.title = WQExternalStore.categories[index];
        config.image = [UIImage systemImageNamed:WQExternalStore.categorySymbols[index]];
        config.imagePlacement = NSDirectionalRectEdgeTop; config.imagePadding = 5;
        config.contentInsets = NSDirectionalEdgeInsetsMake(5, 0, 4, 0);
        config.preferredSymbolConfigurationForImage = [UIImageSymbolConfiguration configurationWithPointSize:19 weight:UIImageSymbolWeightSemibold];
        config.titleTextAttributesTransformer = ^NSDictionary<NSAttributedStringKey,id> *(NSDictionary<NSAttributedStringKey,id> *attrs) {
            NSMutableDictionary *result = [attrs mutableCopy]; result[NSFontAttributeName] = extFont(10, UIFontWeightHeavy); return result;
        };
        UIButton *tab = [UIButton buttonWithConfiguration:config primaryAction:nil];
        tab.tag = (NSInteger)index; [tab addTarget:self action:@selector(selectTab:) forControlEvents:UIControlEventTouchUpInside];
        tab.accessibilityIdentifier = [@"external.tab." stringByAppendingFormat:@"%lu", (unsigned long)index];
        [tabs addObject:tab];
    }
    _tabs = [tabs copy];
    UIStackView *tabBar = extStack(_tabs, UILayoutConstraintAxisHorizontal, 0);
    tabBar.distribution = UIStackViewDistributionFillEqually;
    [self.view addSubview:top]; [self.view addSubview:_table]; [self.view addSubview:tabBar];
    _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    _spinner.color = extRed(); _spinner.hidesWhenStopped = YES; _spinner.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_spinner];
    [NSLayoutConstraint activateConstraints:@[
        [top.topAnchor constraintEqualToAnchor:safe.topAnchor constant:7],
        [top.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:14],
        [top.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14],
        [_table.topAnchor constraintEqualToAnchor:top.bottomAnchor constant:5],
        [_table.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:14],
        [_table.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-14],
        [_table.bottomAnchor constraintEqualToAnchor:tabBar.topAnchor constant:-4],
        [tabBar.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:4],
        [tabBar.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-4],
        [tabBar.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-2],
        [tabBar.heightAnchor constraintEqualToConstant:56],
        [_spinner.centerXAnchor constraintEqualToAnchor:_table.centerXAnchor],
        [_spinner.centerYAnchor constraintEqualToAnchor:_table.centerYAnchor],
    ]];
    [self updateTabAppearance];
    [self adaptHeight];
    [self refresh];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh) name:UIApplicationDidBecomeActiveNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(onlineChanged) name:@"WQExternalOnlineChanged" object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(refresh) name:@"WQExternalOnlineCatalogChanged" object:nil];
    [self onlineChanged];
}

- (void)adaptHeight {
    BOOL compact = self.traitCollection.verticalSizeClass == UIUserInterfaceSizeClassCompact;
    _statusPanel.hidden = compact;
    _scope.hidden = compact;
}
- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    [self adaptHeight];
}

- (UIView *)statusCard:(NSString *)title value:(NSString *)value symbol:(NSString *)symbol detail:(UILabel *)providedDetail {
    UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:symbol]];
    icon.tintColor = extRed(); icon.contentMode = UIViewContentModeScaleAspectFit;
    [icon.widthAnchor constraintEqualToConstant:20].active = YES;
    UILabel *name = extLabel(title, 10, UIFontWeightMedium, extGray());
    UILabel *detail = providedDetail ?: extLabel(value, 13, UIFontWeightHeavy, UIColor.whiteColor);
    detail.adjustsFontSizeToFitWidth = YES; detail.minimumScaleFactor = 0.65;
    UIStackView *words = extStack(@[name, detail], UILayoutConstraintAxisVertical, 2);
    UIStackView *line = extStack(@[icon, words], UILayoutConstraintAxisHorizontal, 6);
    line.alignment = UIStackViewAlignmentCenter;
    UIView *panel = extPanel(); extPin(line, panel, 8);
    return panel;
}

- (void)openWQ {
    if (!_busy && WQExternalOnlineService().authorized && self.openBrowser) self.openBrowser();
}

- (void)onlineChanged {
    id<WQExternalOnlineProtocol> online = WQExternalOnlineService();
    _expiryLabel.text = online.expiryText ?: @"—";
    _scope.text = online.message.length ? online.message :
        [NSString stringWithFormat:@"%@ • aplicação em cópias locais", online.syncText ?: @"Desconectado"];
}
- (void)manualRefresh {
    if (!WQExternalOnlineService().authorized) return;
    [WQExternalOnlineService() refreshCatalog];
    [self refresh];
}
- (void)accountOptions {
    UIAlertController *menu = [UIAlertController alertControllerWithTitle:@"External iOS" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [menu addAction:[UIAlertAction actionWithTitle:@"Pasta de projetos locais" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        NSString *path = [WQExternalOnlineService() prepareWorkspace];
        [self alertTitle:@"Projetos locais" message:path.length ? @"No app Arquivos, abra WQ Files → WQ External → Projetos locais. Adicione uma cópia dos seus próprios arquivos de projeto na subpasta correspondente ao identificador do pacote antes de aplicar." : @"Não foi possível preparar a pasta."];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Restaurar projetos locais" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        if (self->_busy) return;
        [self setBusy:YES];
        [WQExternalOnlineService() restoreLocalTransactions:^(BOOL ok, NSString *message) {
            [self setBusy:NO]; [self refresh]; [self alertTitle:ok ? @"Restaurado" : @"Não concluído" message:message];
        }];
    }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Sair" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a) { [WQExternalOnlineService() logout]; }]];
    [menu addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:menu animated:YES completion:nil];
}

- (void)updateTabAppearance {
    for (UIButton *button in _tabs) {
        BOOL selected = (NSUInteger)button.tag == _category;
        UIButtonConfiguration *c = button.configuration;
        c.title = WQExternalStore.categories[(NSUInteger)button.tag];
        c.baseForegroundColor = selected ? extRed() : extGray();
        button.configuration = c;
        button.accessibilityTraits = UIAccessibilityTraitButton | (selected ? UIAccessibilityTraitSelected : 0);
    }
    _categoryLabel.text = WQExternalStore.categoryTitles[_category];
}
- (void)selectTab:(UIButton *)button {
    if (_busy || !WQExternalOnlineService().authorized || (NSUInteger)button.tag == _category) return;
    _category = (NSUInteger)button.tag;
    [self updateTabAppearance]; [self refresh];
}

- (void)setBusy:(BOOL)busy {
    _busy = busy; _import.enabled = !busy; _refresh.enabled = !busy; _browser.enabled = !busy;
    _table.userInteractionEnabled = !busy;
    for (UIButton *b in _tabs) b.enabled = !busy;
    if (busy) [_spinner startAnimating]; else [_spinner stopAnimating];
}
- (void)alertTitle:(NSString *)title message:(NSString *)message {
    if (!self.view.window) return;
    if (self.presentedViewController) {
        // UIKit is still closing the native document picker.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!self.presentedViewController) [self alertTitle:title message:message];
        });
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}
- (void)refresh {
    if (_busy) return;
    [self performWork:nil];
}
- (void)performWork:(NSString *(^)(void))action {
    if (_busy) return;
    [self setBusy:YES];
    [_thumbnails removeAllObjects];
    NSUInteger category = _category;
    WQExternalStore *store = _store;
    dispatch_async(extFileQueue(), ^{
        NSString *message = action ? action() : nil;
        NSMutableArray *all = [NSMutableArray array];
        NSError *readError = nil;
        NSUInteger total = 0;
        for (NSUInteger i = 0; i < WQExternalStore.categories.count; i++) {
            NSArray *entries = [store entriesForCategory:i error:&readError];
            if (!entries) break;
            for (NSDictionary *entry in entries) if ([entry[@"active"] boolValue]) total++;
            [all addObject:entries];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self setBusy:NO];
            if (readError || all.count <= category) {
                self->_rows = @[];
                self->_activeLabel.text = @"—"; self->_countLabel.text = @"—";
                self->_emptyLabel.text = @"Não foi possível ler a biblioteca.";
            } else {
                NSArray *onlineRows = [WQExternalOnlineService() entriesForCategory:(NSInteger)category] ?: @[];
                self->_rows = [all[category] arrayByAddingObjectsFromArray:onlineRows];
                NSMutableSet *activeIDs = [NSMutableSet set];
                for (NSUInteger c = 0; c < WQExternalStore.categories.count; c++) {
                    for (NSDictionary *entry in [WQExternalOnlineService() entriesForCategory:(NSInteger)c])
                        if ([entry[@"active"] boolValue] && entry[@"identifier"]) [activeIDs addObject:entry[@"identifier"]];
                }
                self->_activeLabel.text = [NSString stringWithFormat:@"%lu", (unsigned long)(total + activeIDs.count)];
                self->_countLabel.text = [NSString stringWithFormat:@"%lu %@", (unsigned long)self->_rows.count, self->_rows.count == 1 ? @"item" : @"itens"];
                self->_emptyLabel.text = [NSString stringWithFormat:@"Nenhum arquivo disponível na aba %@.", WQExternalStore.categories[category]];
            }
            self->_emptyLabel.hidden = self->_rows.count != 0;
            [self->_table reloadData];
            if (readError) [self alertTitle:@"Biblioteca" message:readError.localizedDescription];
            else if (message) {
                BOOL failure = [message hasPrefix:@"Erro:"];
                NSString *title = failure ? @"Não concluído" : @"Concluído";
                if ([message hasPrefix:@"ARQUIVO ATIVADO"]) title = @"ATIVADO";
                else if ([message hasPrefix:@"ARQUIVO DESATIVADO"]) title = @"DESATIVADO";
                [self alertTitle:title message:message];
            }
        });
    });
}
- (void)importFiles {
    if (_busy) return;
    _importCategory = _category;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeData, UTTypeItem] asCopy:YES];
    picker.allowsMultipleSelection = YES; picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    (void)controller;
    if (!urls.count) return;
    NSUInteger category = _importCategory;
    WQExternalStore *store = _store;
    // The selected copies are imported off the main thread; the originals stay untouched.
    [self performWork:^NSString *{
        NSUInteger imported = 0;
        NSMutableArray<NSString *> *errors = [NSMutableArray array];
        for (NSURL *url in urls) {
            BOOL accessed = [url startAccessingSecurityScopedResource];
            NSError *error = nil;
            if ([store importFile:url category:category error:&error]) imported++;
            else [errors addObject:[NSString stringWithFormat:@"%@: %@", url.lastPathComponent, error.localizedDescription ?: @"falha ao importar"]];
            if (accessed) [url stopAccessingSecurityScopedResource];
        }
        if (errors.count) return [NSString stringWithFormat:@"Erro: %lu de %lu arquivos adicionados.\n%@", (unsigned long)imported, (unsigned long)urls.count, [errors componentsJoinedByString:@"\n"]];
        return [NSString stringWithFormat:@"%lu arquivo(s) adicionado(s).", (unsigned long)imported];
    }];
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    (void)tableView; (void)section; return (NSInteger)_rows.count;
}
- (CGFloat)tableView:(UITableView *)tableView heightForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView; (void)indexPath; return _category == 2 ? 117 : 86;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    NSDictionary *row = _rows[(NSUInteger)indexPath.row];
    BOOL active = [row[@"active"] boolValue];
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone; cell.backgroundColor = UIColor.blackColor;
    UIView *panel = extPanel(); panel.layer.borderColor = active ? extRed().CGColor : extBorder().CGColor;
    if (active) { panel.layer.shadowColor = extRed().CGColor; panel.layer.shadowOpacity = 0.3; panel.layer.shadowRadius = 5; panel.layer.shadowOffset = CGSizeZero; }
    [cell.contentView addSubview:panel];
    [NSLayoutConstraint activateConstraints:@[
        [panel.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:4],
        [panel.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-4],
        [panel.leadingAnchor constraintEqualToAnchor:cell.contentView.leadingAnchor constant:1],
        [panel.trailingAnchor constraintEqualToAnchor:cell.contentView.trailingAnchor constant:-1]
    ]];
    UIImage *fallback = [UIImage imageNamed:@"ExternalFileIcon"] ?: [UIImage systemImageNamed:@"doc.fill"];
    UIImageView *thumbnail = [[UIImageView alloc] initWithImage:fallback];
    thumbnail.tintColor = extRed(); thumbnail.contentMode = UIViewContentModeScaleAspectFill;
    thumbnail.layer.cornerRadius = 11; thumbnail.clipsToBounds = YES;
    CGFloat iconSize = _category == 2 ? 74 : 47;
    [thumbnail.widthAnchor constraintEqualToConstant:iconSize].active = YES;
    [thumbnail.heightAnchor constraintEqualToConstant:iconSize].active = YES;
    if (_category == 2 && row[@"url"]) [self loadThumbnail:row[@"url"] inView:thumbnail];

    UILabel *name = extLabel(row[@"name"], 14, UIFontWeightHeavy, UIColor.whiteColor);
    name.numberOfLines = 2; name.adjustsFontSizeToFitWidth = YES; name.minimumScaleFactor = 0.75;
    UILabel *category = extLabel(WQExternalStore.categoryTitles[_category], 10, UIFontWeightBlack, extRed());
    UILabel *state = extLabel([row[@"pending"] boolValue] ? @"RESTAURAÇÃO PENDENTE" : (active ? @"ATIVO" : ([row[@"online"] boolValue] ? @"ONLINE" : @"DISPONÍVEL")), 10, UIFontWeightSemibold, active ? extRed() : extGray());
    UIStackView *words = extStack(@[name, category, state], UILayoutConstraintAxisVertical, 2);
    UIButton *toggle = extButton(active ? @"Desativar" : @"Ativar", @"", active, self, @selector(toggleRow:));
    toggle.tag = indexPath.row; toggle.accessibilityLabel = [NSString stringWithFormat:@"%@ %@", active ? @"Desativar" : @"Ativar", row[@"name"]];
    [toggle setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *line = extStack(@[thumbnail, words, toggle], UILayoutConstraintAxisHorizontal, 9);
    line.alignment = UIStackViewAlignmentCenter; extPin(line, panel, 10);
    return cell;
}
- (void)loadThumbnail:(NSURL *)url inView:(UIImageView *)imageView {
    UIImage *cached = [_thumbnails objectForKey:url]; if (cached) { imageView.image = cached; return; }
    NSCache *cache = _thumbnails;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
        if (!source) return;
        NSDictionary *options = @{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
            (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform:@YES,
            (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@180};
        CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(source, 0, (__bridge CFDictionaryRef)options);
        CFRelease(source); if (!cg) return;
        UIImage *image = [UIImage imageWithCGImage:cg]; CGImageRelease(cg);
        [cache setObject:image forKey:url];
        dispatch_async(dispatch_get_main_queue(), ^{ if (imageView.superview) imageView.image = image; });
    });
}
- (void)toggleRow:(UIButton *)sender {
    if (_busy || sender.tag < 0 || (NSUInteger)sender.tag >= _rows.count) return;
    [self toggleEntry:_rows[(NSUInteger)sender.tag]];
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    if (!_busy && (NSUInteger)indexPath.row < _rows.count) [self toggleEntry:_rows[(NSUInteger)indexPath.row]];
}
- (void)toggleOnline:(NSDictionary *)row password:(NSString *)password {
    [self setBusy:YES];
    __weak typeof(self) weakSelf = self;
    [WQExternalOnlineService() togglePackage:row[@"identifier"] password:password completion:^(BOOL ok, NSString *message) {
        typeof(self) selfRef = weakSelf; if (!selfRef) return;
        [selfRef setBusy:NO]; [selfRef refresh];
        [selfRef alertTitle:ok ? @"Concluído" : @"Não concluído" message:message];
    }];
}
- (void)toggleEntry:(NSDictionary *)row {
    if (!WQExternalOnlineService().authorized) return;
    if ([row[@"online"] boolValue]) {
        if ([row[@"passwordProtected"] boolValue] && ![row[@"active"] boolValue]) {
            UIAlertController *prompt = [UIAlertController alertControllerWithTitle:@"Senha do pacote" message:@"Informe a senha fornecida pelo autor." preferredStyle:UIAlertControllerStyleAlert];
            [prompt addTextFieldWithConfigurationHandler:^(UITextField *field) { field.secureTextEntry = YES; }];
            [prompt addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
            [prompt addAction:[UIAlertAction actionWithTitle:@"Aplicar" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [self toggleOnline:row password:prompt.textFields.firstObject.text];
            }]];
            [self presentViewController:prompt animated:YES completion:nil];
        } else [self toggleOnline:row password:nil];
        return;
    }
    BOOL activate = ![row[@"active"] boolValue]; NSString *name = row[@"name"];
    WQExternalStore *store = _store; NSUInteger category = _category;
    [self performWork:^NSString *{
        NSError *error = nil;
        if ([store setActive:activate name:name category:category error:&error])
            return activate ? @"ARQUIVO ATIVADO NA BIBLIOTECA LOCAL." : @"ARQUIVO DESATIVADO COM SUCESSO.";
        return [@"Erro: " stringByAppendingString:error.localizedDescription ?: @"operação não concluída"];
    }];
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    NSDictionary *row = _rows[(NSUInteger)indexPath.row];
    if (_busy || [row[@"active"] boolValue] || [row[@"online"] boolValue]) return nil;
    NSString *name = row[@"name"]; NSUInteger category = _category;
    __weak typeof(self) weakSelf = self;
    UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"Excluir" handler:^(__unused UIContextualAction *action, __unused UIView *view, void (^done)(BOOL)) {
        done(NO);
        typeof(self) selfRef = weakSelf; if (!selfRef || selfRef->_busy) return;
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Excluir arquivo?" message:name preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"Cancelar" style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:@"Excluir" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *a) {
            WQExternalStore *store = selfRef->_store;
            [selfRef performWork:^NSString *{
                NSError *error = nil;
                return [store removeInactiveFile:name category:category error:&error] ? @"Arquivo excluído." : [@"Erro: " stringByAppendingString:error.localizedDescription ?: @"não foi possível excluir"];
            }];
        }]];
        [selfRef presentViewController:alert animated:YES completion:nil];
    }];
    UISwipeActionsConfiguration *config = [UISwipeActionsConfiguration configurationWithActions:@[remove]];
    config.performsFirstActionWithFullSwipe = NO; return config;
}
@end
