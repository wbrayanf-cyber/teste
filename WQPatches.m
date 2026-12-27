#import "WQPatches.h"
#import "WQPatchStore.h"
#import "WQLocalization.h"
#import "WQTheme.h"
#import "WQUI.h"
#import "WQApps.h"
#import "WQAppsImportSupport.h"
#import "WQFileImportPicker.h"
#import "WQPatchTarget.h"
#include <string.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSString *const WQPatchesChanged = @"WQLocalPatchesChanged";

// Apps imports/restores and Patches now serialize through the same I/O queue.
static dispatch_queue_t patchQueue(void) { return wq_io(); }

static WQPatchStore *patchStore(void)
{
    static WQPatchStore *store;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        store = [[WQPatchStore alloc] initWithHome:NSHomeDirectory()];
        // Clean only previous package export folders bearing our UUID prefix.
        // This runs once, before any export is created in this process.
        NSString *tmp = NSTemporaryDirectory();
        for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:tmp error:NULL]) {
            NSString *prefix = @"WQPatchExport-";
            if (![name hasPrefix:prefix] || ![[NSUUID alloc] initWithUUIDString:[name substringFromIndex:prefix.length]]) continue;
            NSString *path = [tmp stringByAppendingPathComponent:name];
            NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:NULL];
            if ([attributes[NSFileType] isEqual:NSFileTypeDirectory])
                [NSFileManager.defaultManager removeItemAtPath:path error:NULL];
        }
    });
    return store;
}

// Reuse the actual Data Folder paths shown by Apps. A path alone is not
// permission; destination writes require a matching system folder grant.
@interface WQPatchAppPicker : UITableViewController <UISearchResultsUpdating>
@property (nonatomic, copy) void (^selected)(NSDictionary *);
@property (nonatomic, copy) void (^cancelled)(void);
@end
@implementation WQPatchAppPicker {
    NSArray<NSDictionary *> *_allApps;
    NSArray<NSDictionary *> *_visibleApps;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = WQLocalized(@"Select application");
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
    _allApps = wq_patch_app_choices();
    _visibleApps = _allApps;
    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.obscuresBackgroundDuringPresentation = NO;
    search.searchResultsUpdater = self;
    self.navigationItem.searchController = search;
    self.definesPresentationContext = YES;
}
- (void)cancel { if (self.cancelled) self.cancelled(); }
- (void)updateSearchResultsForSearchController:(UISearchController *)searchController
{
    NSString *query = searchController.searchBar.text ?: @"";
    _visibleApps = !query.length ? _allApps : [_allApps filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *app, __unused NSDictionary *bindings) {
        return [app[@"appName"] localizedCaseInsensitiveContainsString:query] || [app[@"appID"] localizedCaseInsensitiveContainsString:query];
    }]];
    [self.tableView reloadData];
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { (void)tableView; return 2; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { (void)tableView; return section == 0 ? (NSInteger)_visibleApps.count : 1; }
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    (void)tableView;
    return section == 0 && !_allApps.count ? WQLocalized(@"Open Apps or Data of apps to load its data folders. Other authorized folders can be selected separately.") : nil;
}
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    (void)tableView;
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    if (indexPath.section == 0) {
        NSDictionary *app = _visibleApps[(NSUInteger)indexPath.row];
        cell.textLabel.text = app[@"appName"];
        cell.detailTextLabel.text = app[@"appID"];
    } else cell.textLabel.text = WQLocalized(@"Other authorized folder");
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        NSDictionary *app = _visibleApps[(NSUInteger)indexPath.row];
        if (self.selected) self.selected(app);
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:WQLocalized(@"Enter application name") message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) { field.placeholder = WQLocalized(@"Application name"); }];
    [alert addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Continue") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSString *name = [weakAlert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (name.length && self.selected) self.selected(@{@"appName": name, @"appID": @""});
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}
@end

@interface WQPatchesViewController () <UIDocumentPickerDelegate>
@end

@implementation WQPatchesViewController {
    NSArray<NSDictionary *> *_entries;
    BOOL _busy;
    BOOL _loadFailed;
    BOOL _creatingPackage;
    BOOL _choosingPatch;
    BOOL _choosingFolder;
    BOOL _sourcePackage;
    NSURL *_sourceURL;
    NSDictionary *_selectedApp;
    NSString *_defaultDestination;
    NSString *_relativeFolder;
    NSString *_pendingAppDestination;
    NSString *_reauthorizingID;
    NSDictionary *_initialApp;
    BOOL _didAppear;
    UIBarButtonItem *_add;
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (instancetype)initCreatingPatchForAppName:(NSString *)appName bundleID:(NSString *)bundleID
                                   dataRoot:(NSString *)dataRoot relativeFolder:(NSString *)relativeFolder
{
    if ((self = [self init])) {
        _initialApp = @{@"appName": appName ?: bundleID ?: @"", @"appID": bundleID ?: @"",
                        @"dataRoot": dataRoot ?: @""};
        _relativeFolder = [relativeFolder copy];
    }
    return self;
}

- (void)beginInitialImportIfReady
{
    if (!_initialApp || !_didAppear || _busy || _loadFailed || _choosingPatch || self.presentedViewController) return;
    _selectedApp = _initialApp;
    _initialApp = nil;
    [self pickPatchFileForPackage:NO];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    _didAppear = YES;
    [self beginInitialImportIfReady];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    _didAppear = NO;
}

- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = WQLocalized(@"Patches");
    if (wq_prism_enabled()) wq_prism_install_background(self);
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAlways;
    _entries = @[];
    __weak typeof(self) weakSelf = self;
    UIAction *importAction = [UIAction actionWithTitle:WQLocalized(@"Create patch / import package")
        image:[UIImage systemImageNamed:@"square.and.arrow.down"] identifier:nil
        handler:^(__unused UIAction *action) { [weakSelf pickPatchFileForPackage:NO]; }];
    UIAction *createAction = [UIAction actionWithTitle:WQLocalized(@"Create patch package")
        image:[UIImage systemImageNamed:@"doc.badge.plus"] identifier:nil
        handler:^(__unused UIAction *action) { [weakSelf pickPatchFileForPackage:YES]; }];
    _add = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"plus"] menu:[UIMenu menuWithChildren:@[importAction, createAction]]];
    _add.accessibilityLabel = WQLocalized(@"Patch actions");
    self.navigationItem.rightBarButtonItem = _add;
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 78;
    self.refreshControl = [UIRefreshControl new];
    [self.refreshControl addTarget:self action:@selector(refresh) forControlEvents:UIControlEventValueChanged];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(patchesChanged:) name:WQPatchesChanged object:nil];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    self.view.tintColor = wq_theme_accent();
    [self refresh];
}

- (void)showError:(NSError *)error
{
    if (error && self.view.window) wq_alert_kept(self, @"Patch operation failed", WQVerbatim(error.localizedDescription));
}

- (void)setBusy:(BOOL)busy
{
    _busy = busy;
    _add.enabled = !busy && !_loadFailed && !_choosingPatch;
    self.tableView.allowsSelection = !busy;
    [self.tableView reloadData];
}

- (void)applyEntries:(NSArray<NSDictionary *> *)entries error:(NSError *)error
{
    _loadFailed = entries == nil;
    _entries = entries ?: @[];
    [self.refreshControl endRefreshing];
    [self setBusy:NO];
    [self showError:error];
    [self beginInitialImportIfReady];
}

- (void)patchesChanged:(NSNotification *)notification
{
    (void)notification;
    [self refresh];
}

- (void)refresh
{
    if (_busy || _choosingPatch) return;
    [self setBusy:YES];
    dispatch_async(patchQueue(), ^{
        NSError *error = nil;
        NSArray *entries = [patchStore() entries:&error];
        dispatch_async(dispatch_get_main_queue(), ^{ [self applyEntries:entries error:error]; });
    });
}

- (void)mutate:(BOOL (^)(WQPatchStore *, NSError **))operation
{
    if (_busy || _loadFailed || _choosingPatch) return;
    [self setBusy:YES];
    dispatch_async(patchQueue(), ^{
        NSError *error = nil;
        operation(patchStore(), &error);
        NSError *loadError = nil;
        NSArray *entries = [patchStore() entries:&loadError];
        dispatch_async(dispatch_get_main_queue(), ^{
            // Other WQ windows share the same store. Notify while this one is
            // still busy, so only the other windows request a refresh.
            [NSNotificationCenter.defaultCenter postNotificationName:WQPatchesChanged object:nil];
            [self applyEntries:entries error:error ?: loadError];
        });
    });
}

- (void)pickPatchFileForPackage:(BOOL)create
{
    if (_busy || _loadFailed || _choosingPatch) return;
    _choosingPatch = YES;
    _add.enabled = NO;
    if (create) [self presentPatchFilePicker:YES];
    else if ([_selectedApp[@"dataRoot"] length]) [self promptAppFolder];
    else [self pickApplication];
}

// Same copied-file picker as Data Folder → Import Files. For an app patch,
// choose the real app and its folder first, then choose the incoming file.
- (void)presentPatchFilePicker:(BOOL)create
{
    _creatingPackage = create;
    [self presentViewController:WQFileImportPicker(self, NO) animated:YES completion:nil];
}

// UIAlertController is still being dismissed when its action runs.
- (void)afterCreationModal:(void (^)(void))next retries:(NSUInteger)retries
{
    if (!_choosingPatch) return;
    if (!self.view.window || !retries) { [self resetCreation]; [self refresh]; return; }
    if (!self.presentedViewController) { next(); return; }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [self afterCreationModal:next retries:retries - 1];
    });
}

- (void)promptAppFolder
{
    NSString *root = _selectedApp[@"dataRoot"];
    if (!root.length || ![_selectedApp[@"appID"] length]) {
        [self resetCreation]; [self refresh]; return;
    }
    NSString *message = [NSString stringWithFormat:@"%@\n%@\n\n%@", _selectedApp[@"appName"], root,
        WQLocalized(@"Enter the destination folder relative to the app's Data Folder. Leave empty for its root.")];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:WQLocalized(@"Patch destination folder") message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = self->_relativeFolder ?: @"Documents";
        field.placeholder = @"Documents/folder";
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Cancel") style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *action) {
        [self resetCreation]; [self refresh];
    }]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Import Files") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        self->_relativeFolder = weakAlert.textFields.firstObject.text ?: @"";
        [self afterCreationModal:^{ [self presentPatchFilePicker:NO]; } retries:30];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

// A new package is not installed or activated until it is imported.
// Wait for the destination alert's dismissal even for a very small payload.
- (void)presentPackageAtPath:(NSString *)output folder:(NSString *)folder retries:(NSUInteger)retries
{
    if (!self.view.window || !retries) {
        [self setBusy:NO];
        dispatch_async(patchQueue(), ^{ [NSFileManager.defaultManager removeItemAtPath:folder error:NULL]; });
        return;
    }
    if (self.presentedViewController) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self presentPackageAtPath:output folder:folder retries:retries - 1];
        });
        return;
    }
    UIActivityViewController *share = [[UIActivityViewController alloc]
        initWithActivityItems:@[[NSURL fileURLWithPath:output]] applicationActivities:nil];
    share.popoverPresentationController.barButtonItem = _add;
    share.completionWithItemsHandler = ^(__unused UIActivityType type, __unused BOOL completed,
                                         __unused NSArray *items, __unused NSError *shareError) {
        dispatch_async(patchQueue(), ^{ [NSFileManager.defaultManager removeItemAtPath:folder error:NULL]; });
    };
    [self setBusy:NO];
    [self presentViewController:share animated:YES completion:nil];
}

- (void)createPackageWithURL:(NSURL *)url destination:(NSString *)destination
{
    if (_busy || _loadFailed) return;
    [self setBusy:YES];
    dispatch_async(patchQueue(), ^{
        NSError *error = nil;
        WQPatchStore *store = patchStore();
        NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:
            [@"WQPatchExport-" stringByAppendingString:NSUUID.UUID.UUIDString]];
        NSString *filename = [url.lastPathComponent stringByAppendingPathExtension:@"wqpatch"];
        if (!filename.length || [filename lengthOfBytesUsingEncoding:NSUTF8StringEncoding] > 255)
            filename = @"Patch.wqpatch";
        NSString *output = [folder stringByAppendingPathComponent:filename];
        BOOL ok = [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:NO
                                                            attributes:@{NSFilePosixPermissions: @0700} error:&error];
        if (ok) {
            __block BOOL created = NO;
            __block NSError *operationError = nil;
            BOOL coordinated = WQAppsCoordinatePickedImport(url, &error, ^(NSURL *readURL) {
                NSError *localError = nil;
                created = [store createPackageFromFile:readURL.path destination:destination toPath:output error:&localError];
                operationError = localError;
            });
            ok = coordinated && created;
            if (operationError) error = operationError;
        }
        if (!ok) [NSFileManager.defaultManager removeItemAtPath:folder error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!ok) { [self setBusy:NO]; [self showError:error]; return; }
            [self presentPackageAtPath:output folder:folder retries:30];
        });
    });
}

- (void)resetCreation
{
    _creatingPackage = NO;
    _choosingFolder = NO;
    _choosingPatch = NO;
    _sourcePackage = NO;
    _sourceURL = nil;
    _selectedApp = nil;
    _defaultDestination = nil;
    _relativeFolder = nil;
    _pendingAppDestination = nil;
    _reauthorizingID = nil;
    _add.enabled = !_busy && !_loadFailed;
}

- (void)pickAuthorizedFolder
{
    _choosingFolder = YES;
    if (!wq_present_folder_picker(self, self, NO)) { [self resetCreation]; [self refresh]; }
}

- (void)pickApplication
{
    WQPatchAppPicker *picker = [[WQPatchAppPicker alloc] initWithStyle:UITableViewStyleInsetGrouped];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:picker];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    nav.modalInPresentation = YES;
    __weak typeof(self) weakSelf = self;
    picker.cancelled = ^{
        [weakSelf dismissViewControllerAnimated:YES completion:^{ [weakSelf resetCreation]; [weakSelf refresh]; }];
    };
    picker.selected = ^(NSDictionary *app) {
        WQPatchesViewController *owner = weakSelf;
        if (!owner) return;
        owner->_selectedApp = [app copy];
        [owner dismissViewControllerAnimated:YES completion:^{
            if ([app[@"dataRoot"] length]) [owner promptAppFolder];
            else [owner presentPatchFilePicker:NO];
        }];
    };
    [self presentViewController:nav animated:YES completion:nil];
}

- (void)finishAppImportInFolder:(NSURL *)folder
{
    NSURL *source = _sourceURL;
    NSDictionary *app = _selectedApp;
    NSString *destination = _pendingAppDestination;
    BOOL package = _sourcePackage;
    [self resetCreation];
    if (!source || !folder || !destination || ![app[@"dataRoot"] length]) { [self refresh]; return; }
    [self mutate:^BOOL(WQPatchStore *store, NSError **error) {
        return [store importAppFile:source package:package appName:app[@"appName"] appID:app[@"appID"]
                           dataRoot:app[@"dataRoot"] directory:folder destination:destination error:error];
    }];
}

- (void)resolveAppAuthorization
{
    if (!_choosingPatch || !_pendingAppDestination.length) return;
    // Reuse an exact matching, live bookmark before asking for a new grant.
    // Do not convert the displayed data path into a security scoped URL.
    NSString *destination = _pendingAppDestination;
    NSDictionary *app = [_selectedApp copy];
    dispatch_async(patchQueue(), ^{
        NSURL *folder = [patchStore() savedAuthorizationForAppID:app[@"appID"] dataRoot:app[@"dataRoot"] destination:destination];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self->_choosingPatch || ![self->_pendingAppDestination isEqual:destination] ||
                ![self->_selectedApp isEqual:app]) return;
            [self afterCreationModal:^{
                if (folder) [self finishAppImportInFolder:folder];
                else [self pickAuthorizedFolder];
            } retries:30];
        });
    });
}

- (void)promptForAppDestination
{
    NSString *root = _selectedApp[@"dataRoot"];
    NSString *message = [NSString stringWithFormat:@"%@\n%@\n\n%@", _selectedApp[@"appName"], root,
        WQLocalized(@"Confirm the file path relative to this Data Folder. If there is no saved permission, choose its exact folder in Files.")];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:WQLocalized(@"Patch destination") message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = self->_defaultDestination;
        field.placeholder = @"Documents/folder/file.ext";
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Cancel") style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *action) {
        [self resetCreation]; [self refresh];
    }]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Add") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSString *destination = weakAlert.textFields.firstObject.text ?: @"";
        const char *bytes = destination.UTF8String;
        if (!bytes || strlen(bytes) != [destination lengthOfBytesUsingEncoding:NSUTF8StringEncoding] ||
            !WQPatchRelativePath(bytes)) {
            [self afterCreationModal:^{
                wq_alert_kept(self, @"Patch operation failed", WQVerbatim(WQLocalized(@"Enter a valid relative file path.")));
                [self resetCreation]; [self refresh];
            } retries:30];
            return;
        }
        self->_pendingAppDestination = destination;
        [self resolveAppAuthorization];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)prepareDestinationForSource
{
    if ([_selectedApp[@"dataRoot"] length]) {
        if (_relativeFolder.length && !_sourcePackage) {
            // Concatenate without normalizing away invalid or escaping path
            // components; validation happens before a folder grant is opened.
            _defaultDestination = [NSString stringWithFormat:@"%@/%@", _relativeFolder, _defaultDestination.lastPathComponent];
        }
        [self promptForAppDestination];
    } else [self pickAuthorizedFolder];
}

- (void)promptForDestinationInFolder:(NSURL *)folder
{
    NSURL *source = _sourceURL;
    NSDictionary *app = _selectedApp;
    BOOL package = _sourcePackage;
    if (!source || !app || !folder) { [self resetCreation]; [self refresh]; return; }
    NSString *message = [NSString stringWithFormat:@"%@\n%@\n\n%@", app[@"appName"], folder.path,
        WQLocalized(@"Confirm this is the application's authorized folder. Enter the relative file path, including its name. The parent folder must already exist.")];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:WQLocalized(@"Patch destination") message:message preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = self->_defaultDestination;
        field.placeholder = @"folder/file.ext";
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Cancel") style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *action) {
        [self resetCreation]; [self refresh];
    }]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Add") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSString *destination = weakAlert.textFields.firstObject.text ?: @"";
        [self resetCreation];
        [self mutate:^BOOL(WQPatchStore *store, NSError **error) {
            return [store importAuthorizedFile:source package:package appName:app[@"appName"] appID:app[@"appID"] directory:folder destination:destination error:error];
        }];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)handlePickedURL:(NSURL *)url creatingPackage:(BOOL)create
{
    if (_busy || _loadFailed) { [self resetCreation]; return; }
    if (!create) {
        _sourceURL = url;
        _sourcePackage = [url.pathExtension.lowercaseString isEqual:@"wqpatch"];
        if (!_sourcePackage) {
            _defaultDestination = url.lastPathComponent;
            [self prepareDestinationForSource];
            return;
        }
        dispatch_async(patchQueue(), ^{
            NSError *error = nil;
            __block NSDictionary *info = nil;
            __block NSError *operationError = nil;
            BOOL coordinated = WQAppsCoordinatePickedImport(url, &error, ^(NSURL *readURL) {
                NSError *localError = nil;
                info = [patchStore() packageInfo:readURL.path error:&localError];
                operationError = localError;
            });
            if (!coordinated) info = nil;
            if (operationError) error = operationError;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!info) { [self resetCreation]; [self showError:error]; return; }
                self->_defaultDestination = info[@"destination"];
                [self prepareDestinationForSource];
            });
        });
        return;
    }
    // The portable package exports data and a relative path, never a directory grant.
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:WQLocalized(@"Patch destination")
        message:WQLocalized(@"Enter a relative path for the package. The receiving device must select an authorized folder before applying it.")
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *field) {
        field.text = url.lastPathComponent;
        field.placeholder = @"folder/file.ext";
        field.autocapitalizationType = UITextAutocapitalizationTypeNone;
        field.autocorrectionType = UITextAutocorrectionTypeNo;
        field.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Cancel") style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *action) {
        [self resetCreation]; [self refresh];
    }]];
    __weak UIAlertController *weakAlert = alert;
    [alert addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Create") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSString *destination = weakAlert.textFields.firstObject.text ?: @"";
        [self resetCreation];
        [self createPackageWithURL:url destination:destination];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls
{
    NSURL *url = urls.firstObject;
    BOOL folder = _choosingFolder;
    BOOL create = _creatingPackage;
    _choosingFolder = NO;
    _creatingPackage = NO;
    if (!url) { [self resetCreation]; [self refresh]; return; }
    void (^finish)(void) = ^{
        if (folder && self->_reauthorizingID) {
            NSString *identifier = self->_reauthorizingID;
            [self resetCreation];
            [self mutate:^BOOL(WQPatchStore *store, NSError **error) { return [store reauthorize:identifier directory:url error:error]; }];
        } else if (folder && self->_pendingAppDestination) [self finishAppImportInFolder:url];
        else if (folder) [self promptForDestinationInFolder:url];
        else [self handlePickedURL:url creatingPackage:create];
    };
    if (controller.presentingViewController && !controller.isBeingDismissed) {
        [controller dismissViewControllerAnimated:YES completion:finish];
    } else if (controller.transitionCoordinator) {
        [controller.transitionCoordinator animateAlongsideTransition:nil completion:^(__unused id<UIViewControllerTransitionCoordinatorContext> context) { finish(); }];
    } else dispatch_async(dispatch_get_main_queue(), finish);
}

- (void)documentPickerWasCancelled:(UIDocumentPickerViewController *)controller
{
    (void)controller;
    [self resetCreation];
    [self refresh];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { (void)tableView; return 1; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    (void)tableView; (void)section;
    return (NSInteger)_entries.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    (void)tableView; (void)section;
    if (_loadFailed) return WQLocalized(@"Patch storage could not be loaded. Pull down to retry.");
    if (!_entries.count) return WQLocalized(@"No patches yet. Tap + to import or create a package.");
    return WQLocalized(@"App patches use the exact Data Folder destination with write permission. Deactivating restores the original or removes a newly created file.");
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    (void)tableView;
    NSDictionary *entry = _entries[(NSUInteger)indexPath.row];
    NSString *state = entry[@"state"];
    BOOL active = [state isEqual:@"active"];
    BOOL pending = !active && ![state isEqual:@"inactive"];
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    cell.imageView.image = [UIImage systemImageNamed:@"doc.badge.gearshape"];
    cell.imageView.tintColor = active ? UIColor.systemGreenColor : UIColor.secondaryLabelColor;
    cell.textLabel.text = entry[@"name"];
    cell.textLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    cell.textLabel.adjustsFontForContentSizeCategory = YES;
    cell.textLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    NSString *status = WQLocalized(pending ? @"Recovery needed" : active ? @"Patch active" : @"Patch inactive");
    NSString *appLabel = entry[@"appName"] ?: WQLocalized(@"Legacy local patch");
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ · %@\n%@", status, appLabel, entry[@"resolvedDestination"] ?: entry[@"destination"]];
    cell.detailTextLabel.numberOfLines = 3;
    cell.detailTextLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleCaption1];
    cell.detailTextLabel.adjustsFontForContentSizeCategory = YES;
    cell.detailTextLabel.textColor = pending ? UIColor.systemOrangeColor : active ? UIColor.systemGreenColor : UIColor.secondaryLabelColor;
    UIButtonConfiguration *config = [UIButtonConfiguration tintedButtonConfiguration];
    config.title = WQLocalized(pending ? @"Retry" : active ? @"Deactivate patch" : @"Activate patch");
    config.baseForegroundColor = pending ? UIColor.systemOrangeColor : active ? UIColor.systemRedColor : wq_theme_accent();
    config.buttonSize = UIButtonConfigurationSizeSmall;
    UIButton *button = [UIButton buttonWithConfiguration:config primaryAction:nil];
    button.enabled = !_busy && !_choosingPatch;
    __weak typeof(self) weakSelf = self;
    [button addAction:[UIAction actionWithHandler:^(__unused UIAction *action) {
        [weakSelf mutate:^BOOL(WQPatchStore *store, NSError **error) {
            return [store toggle:entry[@"id"] expectedState:state error:error];
        }];
    }] forControlEvents:UIControlEventTouchUpInside];
    [button sizeToFit];
    cell.accessoryView = button;
    return cell;
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
{
    (void)tableView;
    NSDictionary *entry = _entries[(NSUInteger)indexPath.row];
    if (_busy || _choosingPatch || ![entry[@"pathVersion"] isEqual:@3]) return nil;
    __weak typeof(self) weakSelf = self;
    UIContextualAction *authorize = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
        title:WQLocalized(@"Authorize folder again") handler:^(__unused UIContextualAction *action, __unused UIView *view, void (^completion)(BOOL)) {
        completion(YES);
        WQPatchesViewController *owner = weakSelf;
        if (!owner || owner->_busy || owner->_choosingPatch) return;
        owner->_choosingPatch = YES;
        owner->_add.enabled = NO;
        owner->_reauthorizingID = entry[@"id"];
        [owner pickAuthorizedFolder];
    }];
    UISwipeActionsConfiguration *config = [UISwipeActionsConfiguration configurationWithActions:@[authorize]];
    config.performsFirstActionWithFullSwipe = NO;
    return config;
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
{
    (void)tableView;
    NSDictionary *entry = _entries[(NSUInteger)indexPath.row];
    if (_busy || _choosingPatch || !wq_deleting_allowed() || ![entry[@"state"] isEqual:@"inactive"]) return nil;
    __weak typeof(self) weakSelf = self;
    UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive
        title:WQLocalized(@"Delete") handler:^(__unused UIContextualAction *action, __unused UIView *view, void (^completion)(BOOL)) {
        completion(YES);
        if (!wq_deleting_allowed()) return;
        WQPatchesViewController *owner = weakSelf;
        if (!owner) return;
        UIAlertController *ask = [UIAlertController alertControllerWithTitle:WQLocalized(@"Delete patch?")
            message:entry[@"name"] preferredStyle:UIAlertControllerStyleAlert];
        [ask addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
        [ask addAction:[UIAlertAction actionWithTitle:WQLocalized(@"Delete") style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *confirmed) {
            if (wq_deleting_allowed()) [owner mutate:^BOOL(WQPatchStore *store, NSError **error) { return [store remove:entry[@"id"] error:error]; }];
        }]];
        [owner presentViewController:ask animated:YES completion:nil];
    }];
    UISwipeActionsConfiguration *config = [UISwipeActionsConfiguration configurationWithActions:@[remove]];
    config.performsFirstActionWithFullSwipe = NO;
    return config;
}
@end
