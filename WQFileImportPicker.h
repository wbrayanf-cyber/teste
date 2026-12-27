#ifndef WQ_FILE_IMPORT_PICKER_H
#define WQ_FILE_IMPORT_PICKER_H
#import <UIKit/UIKit.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

// The folder browser's "Import Files" and Patches use the same source
// picker. A copied import supplies file bytes, not destination authority.
static inline UIDocumentPickerViewController *WQFileImportPicker(id<UIDocumentPickerDelegate> delegate, BOOL multiple)
{
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc]
        initForOpeningContentTypes:@[UTTypeItem] asCopy:YES];
    picker.allowsMultipleSelection = multiple;
    picker.delegate = delegate;
    return picker;
}
#endif
