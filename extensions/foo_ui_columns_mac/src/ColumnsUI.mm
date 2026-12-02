#import <Cocoa/Cocoa.h>
#include <foobar2000/SDK/foobar2000.h>
#include <foobar2000/SDK/ui_element_mac.h>
#include <foobar2000/SDK/commonObjects-Apple.h>
#include <map>
#include <memory>

DECLARE_COMPONENT_VERSION("Columns UI for Mac", "0.1.0", "Native macOS playlist and user interface based on Columns UI.");

namespace {
enum Alignment { ALIGN_LEFT, ALIGN_RIGHT };
struct ColumnDefinition {
    const char *title;
    bool is_shown = true;
    const char *display_script;
    const char *edit_field = "";
    bool use_custom_sorting_script = false;
    const char *sorting_script = "";
    int width = 100;
    int weight = 1;
    Alignment alignment = ALIGN_LEFT;
};
constexpr ColumnDefinition presets[] = {
#include "default_columns.inc"
};
NSString *const customKey = @"org.columns-ui.mac.customColumns";
NSString *const configChanged = @"org.columns-ui.mac.columnsChanged";

class PlaylistObserver final : public playlist_callback_single_impl_base {
    void (^refresh)();
    void (^redraw)();
public:
    PlaylistObserver(void (^block)(), void (^draw)()) : playlist_callback_single_impl_base(
        flag_on_playlist_switch | flag_on_items_added | flag_on_items_removed | flag_on_items_modified |
        flag_on_items_modified_fromplayback | flag_on_items_reordered | flag_on_items_replaced |
        flag_on_items_selection_change), refresh(block), redraw(draw) {}
    void on_playlist_switch() override { refresh(); }
    void on_items_added(t_size, metadb_handle_list_cref, const bit_array&) override { refresh(); }
    void on_items_removed(const bit_array&, t_size, t_size) override { refresh(); }
    void on_items_modified(const bit_array&) override { refresh(); }
    void on_items_modified_fromplayback(const bit_array&, play_control::t_display_level) override { redraw(); }
    void on_items_reordered(const t_size*, t_size) override { refresh(); }
    void on_items_replaced(const bit_array&, const pfc::list_base_const_t<playlist_callback::t_on_items_replaced_entry>&) override { refresh(); }
    void on_items_selection_change(const bit_array&, const bit_array&) override { refresh(); }
};
}

@interface CUIMacPlaylistController : NSViewController <NSTableViewDataSource, NSTableViewDelegate>
@property(nonatomic, readonly) NSTableView *table;
@end

@implementation CUIMacPlaylistController {
    std::map<std::string, titleformat_object::ptr> _scripts;
    std::unique_ptr<PlaylistObserver> _observer;
    BOOL _refreshing;
    BOOL _pending;
}

- (void)loadView {
    self.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 800, 450)];
    _table = [NSTableView new];
    _table.allowsMultipleSelection = YES;
    _table.usesAlternatingRowBackgroundColors = YES;
    _table.columnAutoresizingStyle = NSTableViewNoColumnAutoresizing;
    _table.target = self;
    _table.doubleAction = @selector(playRow:);
    _table.delegate = self;
    _table.dataSource = self;
    [self configureColumns];
    NSScrollView *scroll = [NSScrollView new];
    scroll.hasHorizontalScroller = YES;
    scroll.hasVerticalScroller = YES;
    scroll.documentView = _table;
    scroll.frame = self.view.bounds;
    scroll.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    [self.view addSubview:scroll];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(customChanged:) name:configChanged object:nil];
    __weak CUIMacPlaylistController *weakSelf = self;
    _observer = std::make_unique<PlaylistObserver>(^{ [weakSelf scheduleRefresh]; }, ^{ [weakSelf redrawVisibleRows]; });
    [self refresh];
}

- (void)addColumn:(NSString *)name expression:(NSString *)expression identifier:(NSString *)identifier
            width:(CGFloat)width visible:(BOOL)visible alignment:(NSTextAlignment)alignment {
    titleformat_object::ptr script;
    if (!titleformat_compiler::get()->compile(script, expression.UTF8String)) return;
    _scripts[identifier.UTF8String] = script;
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:identifier];
    column.title = name;
    column.minWidth = 18;
    column.width = width;
    [column.dataCell setAlignment:alignment];
    [_table addTableColumn:column];
    column.hidden = !visible;
}

- (void)configureColumns {
    _table.autosaveTableColumns = NO;
    for (NSTableColumn *column in _table.tableColumns.copy) [_table removeTableColumn:column];
    _scripts.clear();
    for (auto &preset : presets) {
        NSString *name = @(preset.title);
        [self addColumn:name expression:@(preset.display_script) identifier:name width:preset.width
                visible:preset.is_shown alignment:preset.alignment == ALIGN_RIGHT ? NSTextAlignmentRight : NSTextAlignmentLeft];
    }
    for (NSDictionary *custom in [NSUserDefaults.standardUserDefaults arrayForKey:customKey]) {
        [self addColumn:custom[@"title"] expression:custom[@"script"] identifier:custom[@"id"]
                  width:160 visible:YES alignment:NSTextAlignmentLeft];
    }
    _table.autosaveName = @"ColumnsUI.Mac.Playlist.v1";
    _table.autosaveTableColumns = YES;
    NSMenu *menu = [NSMenu new];
    for (NSTableColumn *column in _table.tableColumns) {
        NSMenuItem *item = [menu addItemWithTitle:column.title action:@selector(toggleColumn:) keyEquivalent:@""];
        item.target = self;
        item.representedObject = column.identifier;
    }
    [menu addItem:NSMenuItem.separatorItem];
    [menu addItemWithTitle:@"Add custom column…" action:@selector(addCustom:) keyEquivalent:@""].target = self;
    NSMenu *remove = [NSMenu new];
    for (NSDictionary *custom in [NSUserDefaults.standardUserDefaults arrayForKey:customKey]) {
        NSMenuItem *item = [remove addItemWithTitle:custom[@"title"] action:@selector(removeCustom:) keyEquivalent:@""];
        item.target = self;
        item.representedObject = custom[@"id"];
    }
    if (remove.numberOfItems)
        [menu addItemWithTitle:@"Remove custom column" action:nil keyEquivalent:@""].submenu = remove;
    _table.headerView.menu = menu;
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action != @selector(toggleColumn:)) return YES;
    NSTableColumn *column = [_table tableColumnWithIdentifier:item.representedObject];
    item.state = column.hidden ? NSControlStateValueOff : NSControlStateValueOn;
    return column.hidden || [_table.tableColumns filteredArrayUsingPredicate:
        [NSPredicate predicateWithFormat:@"hidden == NO"]].count > 1;
}

- (void)toggleColumn:(NSMenuItem *)sender {
    NSTableColumn *column = [_table tableColumnWithIdentifier:sender.representedObject];
    column.hidden = !column.hidden;
}

- (void)removeCustom:(NSMenuItem *)item {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSArray *remaining = [[defaults arrayForKey:customKey] filteredArrayUsingPredicate:
        [NSPredicate predicateWithFormat:@"id != %@", item.representedObject]];
    [defaults setObject:remaining forKey:customKey];
    [NSNotificationCenter.defaultCenter postNotificationName:configChanged object:nil];
}

- (void)addCustom:(id)sender {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Add custom column";
    alert.informativeText = @"Enter a heading and a foobar2000 title-formatting expression.";
    NSTextField *name = [NSTextField textFieldWithString:@""];
    name.placeholderString = @"Heading";
    NSTextField *script = [NSTextField textFieldWithString:@""];
    script.placeholderString = @"[%genre%]";
    NSStackView *fields = [NSStackView stackViewWithViews:@[name, script]];
    fields.orientation = NSUserInterfaceLayoutOrientationVertical;
    fields.frame = NSMakeRect(0, 0, 340, 56);
    fields.alignment = NSLayoutAttributeLeading;
    [name.widthAnchor constraintEqualToConstant:340].active = YES;
    [script.widthAnchor constraintEqualToConstant:340].active = YES;
    alert.accessoryView = fields;
    [alert addButtonWithTitle:@"Add"];
    [alert addButtonWithTitle:@"Cancel"];
    alert.window.initialFirstResponder = name;
    while ([alert runModal] == NSAlertFirstButtonReturn) {
        titleformat_object::ptr compiled;
        if (name.stringValue.length && script.stringValue.length &&
            titleformat_compiler::get()->compile(compiled, script.stringValue.UTF8String)) {
            NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
            NSMutableArray *columns = [[defaults arrayForKey:customKey] mutableCopy] ?: [NSMutableArray new];
            [columns addObject:@{@"id":NSUUID.UUID.UUIDString, @"title":name.stringValue, @"script":script.stringValue}];
            [defaults setObject:columns forKey:customKey];
            [NSNotificationCenter.defaultCenter postNotificationName:configChanged object:nil];
            return;
        }
        alert.informativeText = @"Enter a heading and a valid title-formatting expression.";
    }
}

- (void)customChanged:(NSNotification *)note { [self configureColumns]; [self refresh]; }
- (void)redrawVisibleRows {
    NSRange rows = [_table rowsInRect:_table.visibleRect];
    if (rows.length && NSMaxRange(rows) <= (NSUInteger)_table.numberOfRows)
        [_table reloadDataForRowIndexes:[NSIndexSet indexSetWithIndexesInRange:rows]
                          columnIndexes:[NSIndexSet indexSetWithIndexesInRange:NSMakeRange(0, _table.numberOfColumns)]];
}
- (void)scheduleRefresh {
    if (_pending) return;
    _pending = YES;
    __weak CUIMacPlaylistController *weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf refresh]; });
}
- (void)refresh {
    _pending = NO;
    _refreshing = YES;
    [_table reloadData];
    bit_array_bittable mask(_table.numberOfRows);
    playlist_manager::get()->activeplaylist_get_selection_mask(mask);
    NSMutableIndexSet *selected = [NSMutableIndexSet indexSet];
    t_size count = _table.numberOfRows;
    for (auto i = mask.find_first(true, 0, count); i < count; i = mask.find_next(true, i, count))
        [selected addIndex:i];
    [_table selectRowIndexes:selected byExtendingSelection:NO];
    _refreshing = NO;
}
- (NSInteger)numberOfRowsInTableView:(NSTableView *)table {
    return playlist_manager::get()->activeplaylist_get_item_count();
}
- (id)tableView:(NSTableView *)table objectValueForTableColumn:(NSTableColumn *)col row:(NSInteger)row {
    auto playlists = playlist_manager::get();
    if (row < 0 || (t_size)row >= playlists->activeplaylist_get_item_count()) return @"";
    pfc::string8 value;
    playlists->activeplaylist_item_format_title(row, nullptr, value, _scripts.at([col.identifier UTF8String]),
                                                nullptr, playback_control::display_level_all);
    return @(value.c_str());
}
- (void)tableViewSelectionDidChange:(NSNotification *)note {
    if (_refreshing || _pending) return;
    auto playlists = playlist_manager::get();
    if (playlists->get_active_playlist() == pfc_infinite) return;
    bit_array_bittable selected(playlists->activeplaylist_get_item_count());
    NSIndexSet *indexes = _table.selectedRowIndexes;
    for (NSUInteger i = indexes.firstIndex; i != NSNotFound; i = [indexes indexGreaterThanIndex:i])
        selected.set(i, true);
    playlists->activeplaylist_set_selection(bit_array_true(), selected);
    if (_table.selectedRow >= 0) playlists->activeplaylist_set_focus_item(_table.selectedRow);
}
- (void)playRow:(id)sender {
    NSInteger row = _table.clickedRow;
    if (row >= 0 && (t_size)row < playlist_manager::get()->activeplaylist_get_item_count())
        playlist_manager::get()->activeplaylist_execute_default_action(row);
}
@end

namespace {
class PlaylistElement : public ui_element_mac {
    service_ptr instantiate(service_ptr) override { return fb2k::wrapNSObject([CUIMacPlaylistController new]); }
    bool match_name(const char *name) override { return strcasecmp(name, "columns-ui-playlist") == 0; }
    fb2k::stringRef get_name() override { return fb2k::makeString("Columns UI Playlist"); }
    GUID get_guid() override { return {0xc6f3a5db,0x33c2,0x4490,{0x90,0xaf,0x84,0x13,0x5e,0x53,0x76,0xc0}}; }
};
FB2K_SERVICE_FACTORY(PlaylistElement);
}

@interface CUIMacWindowController : NSViewController <NSMenuDelegate>
@property(nonatomic) CUIMacPlaylistController *playlist;
@property(nonatomic) NSSplitViewController *split;
@property(nonatomic) NSMenu *playlistMenu;
@property(nonatomic) NSPopUpButton *sidebarPicker;
@property(nonatomic) NSTextField *status;
@end

@implementation CUIMacWindowController
- (void)loadView {
    self.view = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 940, 540)];
    self.playlist = [CUIMacPlaylistController new];
    self.split = [NSSplitViewController new];
    self.split.splitView.vertical = YES;
    self.split.splitView.autosaveName = @"ColumnsUI.Mac.Split";
    [self.split addSplitViewItem:[NSSplitViewItem splitViewItemWithViewController:self.playlist]];
    [self addChildViewController:self.split];

    NSPopUpButton *playlists = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:YES];
    [playlists addItemWithTitle:@"Playlists"];
    self.playlistMenu = playlists.menu;
    self.playlistMenu.delegate = self;

    self.sidebarPicker = [NSPopUpButton new];
    [self.sidebarPicker addItemWithTitle:@"Hide sidebar"];
    NSDictionary *names = @{@"albumlist":@"Album List", @"playlist-picker":@"Playlist Picker", @"albumart":@"Album Art"};
    for (NSString *key in [names.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        for (auto element : ui_element_mac::enumerate()) {
            if (element->match_name(key.UTF8String)) {
                [self.sidebarPicker addItemWithTitle:names[key]];
                self.sidebarPicker.lastItem.representedObject = key;
                break;
            }
        }
    }
    self.sidebarPicker.target = self;
    self.sidebarPicker.action = @selector(changeSidebar:);
    NSString *saved = [NSUserDefaults.standardUserDefaults stringForKey:@"ColumnsUI.Mac.Sidebar"];
    if (saved) {
        NSInteger idx = [self.sidebarPicker indexOfItemWithRepresentedObject:saved];
        if (idx >= 0) [self.sidebarPicker selectItemAtIndex:idx];
    }
    [self changeSidebar:nil];

    NSStackView *controls = [NSStackView stackViewWithViews:@[
        playlists, self.sidebarPicker,
        [NSButton buttonWithTitle:@"Previous" target:self action:@selector(previous:)],
        [NSButton buttonWithTitle:@"Play / Pause" target:self action:@selector(playPause:)],
        [NSButton buttonWithTitle:@"Next" target:self action:@selector(nextTrack:)]
    ]];
    self.status = [NSTextField labelWithString:@""];
    NSView *body = self.split.view;
    for (NSView *child in @[controls, body, self.status]) {
        child.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:child];
    }
    [NSLayoutConstraint activateConstraints:@[
        [controls.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:8],
        [controls.topAnchor constraintEqualToAnchor:self.view.topAnchor constant:6],
        [body.topAnchor constraintEqualToAnchor:controls.bottomAnchor constant:6],
        [body.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [body.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [body.bottomAnchor constraintEqualToAnchor:self.status.topAnchor constant:-2],
        [self.status.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:8],
        [self.status.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-2]
    ]];
}
- (void)changeSidebar:(id)sender {
    if (self.split.splitViewItems.count > 1) [self.split removeSplitViewItem:self.split.splitViewItems.firstObject];
    NSString *key = self.sidebarPicker.selectedItem.representedObject;
    if (sender) [NSUserDefaults.standardUserDefaults setObject:key forKey:@"ColumnsUI.Mac.Sidebar"];
    if (!key) return;
    for (auto element : ui_element_mac::enumerate()) {
        if (!element->match_name(key.UTF8String)) continue;
        NSViewController *panel = fb2k::unwrapNSObject(element->instantiate(fb2k::wrapNSObject(@{})));
        if (panel) {
            NSSplitViewItem *item = [NSSplitViewItem sidebarWithViewController:panel];
            item.minimumThickness = 120;
            [self.split insertSplitViewItem:item atIndex:0];
        }
        break;
    }
}
- (void)menuNeedsUpdate:(NSMenu *)menu {
    while (menu.numberOfItems > 1) [menu removeItemAtIndex:1];
    auto playlists = playlist_manager::get();
    for (t_size i = 0; i < playlists->get_playlist_count(); ++i) {
        pfc::string8 name;
        playlists->playlist_get_name(i, name);
        NSMenuItem *item = [menu addItemWithTitle:@(name.c_str()) action:@selector(switchPlaylist:) keyEquivalent:@""];
        item.target = self;
        item.tag = i;
        item.state = i == playlists->get_active_playlist() ? NSControlStateValueOn : NSControlStateValueOff;
    }
}
- (void)switchPlaylist:(NSMenuItem *)item {
    auto playlists = playlist_manager::get();
    if ((t_size)item.tag < playlists->get_playlist_count()) playlists->set_active_playlist(item.tag);
}
- (void)previous:(id)sender { playback_control::get()->previous(); }
- (void)playPause:(id)sender { playback_control::get()->play_or_pause(); }
- (void)nextTrack:(id)sender { playback_control::get()->next(); }
@end

namespace {
NSWindow *window;
NSWindow *openWindow() {
    if (!window) {
        window = [NSWindow windowWithContentViewController:[CUIMacWindowController new]];
        window.title = @"Columns UI";
        window.releasedWhenClosed = NO;
        window.minSize = NSMakeSize(520, 240);
        [window setFrameAutosaveName:@"ColumnsUI.Mac.Window"];
    }
    [window makeKeyAndOrderFront:nil];
    return window;
}
void closeWindow() {
    [window close];
    window = nil;
}
class MacColumnsUI : public user_interface {
    const char *get_name() override { return "Columns UI"; }
    GUID get_guid() override { return {0xf12d0a24,0xa8a4,0x4618,{0x96,0x59,0x6f,0x66,0xde,0x06,0x75,0x24}}; }
    fb2k::hwnd_t init(HookProc_t) override { return (__bridge void *)openWindow(); }
    void shutdown() override { closeWindow(); }
    void activate() override { openWindow(); }
    void hide() override { [window orderOut:nil]; }
    bool is_visible() override { return window.visible && !window.miniaturized; }
    void override_statusbar_text(const char *text) override {
        CUIMacWindowController *controller = (CUIMacWindowController *)window.contentViewController;
        controller.status.stringValue = text ? @(text) : @"";
    }
    void revert_statusbar_text() override { override_statusbar_text(""); }
    void show_now_playing() override {
        t_size list, row;
        auto playlists = playlist_manager::get();
        if (!playlists->get_playing_item_location(&list, &row)) return;
        playlists->set_active_playlist(list);
        CUIMacWindowController *controller = (CUIMacWindowController *)openWindow().contentViewController;
        [controller.playlist refresh];
        [controller.playlist.table scrollRowToVisible:row];
    }
};
class OpenColumnsCommand : public mainmenu_commands {
    t_uint32 get_command_count() override { return 1; }
    GUID get_command(t_uint32) override { return {0x57b47c4c,0x3236,0x4da2,{0x9b,0x28,0x65,0x93,0xd7,0x9d,0xc1,0x49}}; }
    void get_name(t_uint32, pfc::string_base &out) override { out = "Columns UI"; }
    bool get_description(t_uint32, pfc::string_base &out) override { out = "Show the configurable Columns UI window."; return true; }
    GUID get_parent() override { return mainmenu_groups::view; }
    void execute(t_uint32, service_ptr) override { openWindow(); }
};
class WindowCleanup : public initquit {
    void on_quit() override { closeWindow(); }
};
FB2K_SERVICE_FACTORY(MacColumnsUI);
FB2K_SERVICE_FACTORY(OpenColumnsCommand);
FB2K_SERVICE_FACTORY(WindowCleanup);
}
