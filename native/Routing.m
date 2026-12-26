#import "Settings.h"

static NSArray *addresses(void) {
    NSMutableArray *result = [NSMutableArray array];
    for (int n=1;n<=10;++n) [result addObject:@(n)];
    for (char ch='A'; ch<='Z'; ++ch) [result addObject:[NSString stringWithFormat:@"%c",ch]];
    return result;
}
static NSComboBox *appPicker(NSRect rect, NSString *current) {
    NSComboBox *box = [[NSComboBox alloc] initWithFrame:rect];
    box.font = [NSFont systemFontOfSize:12];
    box.stringValue = current ?: @"";
    box.placeholderString = @"com.example.app";
    box.completes = YES;
    box.numberOfVisibleItems = 10;
    [box setAccessibilityLabel:@"App bundle identifier"];
    NSMutableSet *bundles = [NSMutableSet set];
    for (BCDict client in BCState[@"clients"]) if (BCString(client[@"bundle"]).length) [bundles addObject:client[@"bundle"]];
    if (!BCScene) for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications)
        if (app.activationPolicy == NSApplicationActivationPolicyRegular && app.bundleIdentifier.length) [bundles addObject:app.bundleIdentifier];
    [box addItemsWithObjectValues:[bundles.allObjects sortedArrayUsingSelector:@selector(localizedCaseInsensitiveCompare:)]];
    return box;
}
static NSString *clean(NSString *name) { return [name stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]; }

static void launchApp(NSWindow *owner, id name, NSString *value) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = [NSString stringWithFormat:@"Launch on workspace %@",name];
    alert.informativeText = @"Choose an app or type its bundle identifier. Switching here opens it only when no window is already managed.";
    NSComboBox *picker = appPicker(NSMakeRect(0,0,330,28),value);
    alert.accessoryView = picker;
    [alert addButtonWithTitle:@"Save"];
    [alert addButtonWithTitle:@"Cancel"];
    if (value.length) [alert addButtonWithTitle:@"Clear"];
    [alert beginSheetModalForWindow:owner completionHandler:^(NSModalResponse response){
        if (response == NSAlertFirstButtonReturn && clean(picker.stringValue).length)
            BCEdit(@"workspaces",@[@"launch",[name description],clean(picker.stringValue)]);
        else if (response == NSAlertThirdButtonReturn) BCEdit(@"workspaces",@[@"launch",[name description],@"--clear"]);
    }];
}
static void priority(NSNumber *index, NSString *direction) {
    BCPost(BC_SETTINGS,BCJSON(@{@"group":@"priority",@"index":index,@"args":@[direction]}));
}
static void reorder(NSArray *addresses, NSUInteger from, NSUInteger to) {
    if (from >= addresses.count || to >= addresses.count) return;
    NSMutableArray *updated = [addresses mutableCopy];
    [updated exchangeObjectAtIndex:from withObjectAtIndex:to];
    BCPost(BC_SETTINGS,BCJSON(@{@"group":@"order",@"order":updated}));
}
static NSButton *smallButton(NSString *symbol, NSString *hint, CGFloat x, NSView *row, dispatch_block_t action) {
    NSButton *b = BCButton(@"",NSMakeRect(x,NSMidY(row.bounds)-12,24,24),action);
    b.image = BCSymbol(symbol,12);
    b.imagePosition = NSImageOnly;
    b.bordered = NO;
    b.toolTip = hint;
    [b setAccessibilityLabel:hint];
    [row addSubview:b];
    return b;
}

@implementation BCPreferences (Routing)
- (void)editRule:(BCDict)rule {
    NSAlert *sheet = [NSAlert new];
    sheet.messageText = rule ? @"Edit window rule" : @"New window rule";
    sheet.informativeText = @"Choose an app, a title match, or both. Only the text you enter is saved.";
    NSView *form = [[BCFlipped alloc] initWithFrame:NSMakeRect(0,0,388,188)];
    NSComboBox *bundle = appPicker(NSMakeRect(103,1,283,26),rule[@"bundle_id"]);
    [form addSubview:bundle];
    NSArray *matches = @[@[@"",@"Any title"],@[@"title_contains",@"Contains"],@[@"title",@"Equals"]];
    NSString *kind = rule[@"title"] ? @"title" : (rule[@"title_contains"] ? @"title_contains" : @"");
    NSPopUpButton *match = BCPicker(NSMakeRect(100,38,115,26),matches,kind,nil);
    [form addSubview:match];
    NSTextField *title = [NSTextField textFieldWithString:BCString(rule[kind])];
    title.frame = NSMakeRect(222,39,164,24);
    title.placeholderString = @"Title text";
    title.enabled = kind.length > 0;
    [form addSubview:title];
    BCAction(match,^(NSPopUpButton *sender){ title.enabled = [sender.selectedItem.representedObject length] > 0; });
    NSPopUpButton *workspace = BCPicker(NSMakeRect(100,112,130,26),addresses(),rule[@"workspace"] ?: @1,nil);
    NSPopUpButton *which = BCPicker(NSMakeRect(100,149,205,26),@[@[@"first",@"First window"],@[@"all",@"All windows"]],rule[@"windows"] ?: @"first",nil);
    NSString *initial = rule[@"action"] ?: @"route";
    workspace.enabled = which.enabled = [initial isEqual:@"route"];
    NSPopUpButton *action = BCPicker(NSMakeRect(100,75,167,26),@[@"route",@"tile",@"float",@"pin",@"ignore"],initial,^(id chosen){
        workspace.enabled = which.enabled = [chosen isEqual:@"route"];
    });
    [form addSubview:action]; [form addSubview:workspace]; [form addSubview:which];
    NSArray *fields = @[@"Bundle ID",@"Title",@"Action",@"Workspace",@"Apply to"];
    for (NSUInteger i=0;i<fields.count;++i) [form addSubview:BCLabel(fields[i],NSMakeRect(1,6+37*i,94,20),
        12,NSFontWeightMedium,NSColor.labelColor)];
    sheet.accessoryView = form;
    [sheet addButtonWithTitle:rule ? @"Save" : @"Add Rule"];
    [sheet addButtonWithTitle:@"Cancel"];
    [sheet beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse response){
        if (response != NSAlertFirstButtonReturn) return;
        NSMutableDictionary *change = [NSMutableDictionary dictionary];
        change[@"action"] = action.selectedItem.representedObject;
        NSString *key = match.selectedItem.representedObject;
        if (clean(bundle.stringValue).length) change[@"bundle_id"] = clean(bundle.stringValue);
        if (key.length) change[key] = title.stringValue;
        if ([change[@"action"] isEqual:@"route"]) {
            change[@"workspace"] = workspace.selectedItem.representedObject;
            if (rule[@"windows"] || [which.selectedItem.representedObject isEqual:@"all"])
                change[@"windows"] = which.selectedItem.representedObject;
        }
        BCEditRule(change,rule[@"index"]);
    }];
}
- (void)rules {
    __weak BCPreferences *owner = self;
    [self section:@"Window rules" key:@"rules"];
    NSView *row = [self row:@"Add a rule" info:@"Route, float, pin, tile or ignore matching windows." key:nil width:120];
    [row addSubview:BCButton(@"+  Add Rule…",NSMakeRect(BCContent-132,14,118,28),^{ [owner editRule:nil]; })];
    NSArray *all = BCState[@"rules"];
    if (!all.count) {
        [self note:@"Add a rule for an app or a specific title. Dragging or moving a window manually takes priority over its initial route."];
        return;
    }
    [self section:[NSString stringWithFormat:@"Priority order  ·  %lu",all.count] key:nil];
    for (BCDict rule in all) {
        NSString *bundle = BCString(rule[@"bundle_id"]);
        NSString *label = bundle.length ? BCAppName(bundle) : @"Any app";
        NSString *match = bundle.length ? bundle : @"All windows";
        if (rule[@"title_contains"]) match = [NSString stringWithFormat:@"Title contains “%@”",rule[@"title_contains"]];
        if (rule[@"title"]) match = [NSString stringWithFormat:@"Title equals “%@”",rule[@"title"]];
        NSString *action = [rule[@"action"] capitalizedString];
        if (rule[@"workspace"]) action = [NSString stringWithFormat:@"%@ → %@",[rule[@"windows"] isEqual:@"all"] ? @"All" : @"First",rule[@"workspace"]];
        NSNumber *index = rule[@"index"];
        row = [self row:@"" info:@" " key:nil width:0];
        NSImageView *image = [NSImageView imageViewWithImage:bundle.length ? BCIcon(bundle) : BCSymbol(@"macwindow",22)];
        image.frame = NSMakeRect(13,11,34,34);
        [row addSubview:image];
        [row addSubview:BCLabel(label,NSMakeRect(56,9,242,19),13,NSFontWeightMedium,NSColor.labelColor)];
        NSTextField *description = BCLabel(match,NSMakeRect(56,29,270,19),11.5,NSFontWeightRegular,NSColor.secondaryLabelColor);
        description.toolTip = match;
        [row addSubview:description];
        [row addSubview:BCLabel(action,NSMakeRect(337,19,91,20),12,NSFontWeightMedium,BCAccent())];
        smallButton(@"chevron.up",@"Move rule up",427,row,^{ priority(index,@"up"); }).enabled = index.integerValue > 1;
        smallButton(@"chevron.down",@"Move rule down",451,row,^{ priority(index,@"down"); }).enabled = index.unsignedIntegerValue < all.count;
        [row addSubview:BCButton(@"Edit…",NSMakeRect(480,14,66,28),^{ [owner editRule:rule]; })];
        smallButton(@"trash",@"Remove rule",552,row,^{
            BCConfirm(@"Remove this rule?",@"The remaining rules will keep their current order.",@"Remove",^{
                BCEdit(@"rules",@[@"remove",index.stringValue]);
            });
        });
    }
}
- (void)workspaces {
    __weak BCPreferences *owner = self;
    [self section:@"Displays" key:@"displays"];
    self.anchors[@"monitors"] = self.anchors[@"displays"];
    [self toggle:@"Separate workspaces per display" info:@"Give each display an independent set of workspaces 1–10."
              key:@"per_display_workspaces"];
    NSMutableArray *choices = [NSMutableArray arrayWithArray:@[@[@"",@"Default"],@[@"main",@"Main"],@[@"secondary",@"Secondary"]]];
    NSMutableSet *known = [NSMutableSet setWithObjects:@"",@"main",@"secondary",nil];
    for (BCDict screen in BCState[@"screens"]) {
        BCDict display = screen[@"display"];
        [choices addObject:@[display[@"id"],display[@"name"]]];
        [known addObject:display[@"id"]]; [known addObject:display[@"name"]];
    }
    NSMutableDictionary *assignments = [NSMutableDictionary dictionary];
    NSMutableArray *disconnected = [NSMutableArray array];
    for (BCDict a in BCState[@"assignments"]) {
        assignments[a[@"workspace"]] = a;
        NSString *monitor = BCString(a[@"monitor"]);
        if (![known containsObject:monitor]) {
            [disconnected addObject:[NSString stringWithFormat:@"%@  ·  %@",a[@"workspace"],monitor]];
            [choices addObject:@[monitor,[@"Offline  ·  " stringByAppendingString:monitor]]];
        } else if (monitor.length && ![monitor isEqual:@"main"] && ![monitor isEqual:@"secondary"]) {
            BOOL matched = NO;
            for (NSArray *pair in choices) if ([pair[0] isEqual:monitor]) matched = YES;
            if (!matched) [choices addObject:@[monitor,monitor]];
        }
    }
    NSMutableArray *order = [BCPref(@"workspace_order") mutableCopy];
    for (id name in addresses()) if ([name isKindOfClass:NSNumber.class] && ![order containsObject:name]) [order addObject:name];
    for (BCDict c in BCState[@"cards"]) if (![order containsObject:BCAddress(c)]) [order addObject:BCAddress(c)];
    [self section:@"Order, display and launch app" key:@"order"];
    BOOL separate = [BCPref(@"per_display_workspaces") boolValue];
    for (NSUInteger i=0;i<order.count;++i) {
        id name = order[i]; BCDict a = assignments[name];
        BOOL numeric = [name isKindOfClass:NSNumber.class];
        NSString *text = [name description], *monitor = BCString(a[@"monitor"]), *launch = BCString(a[@"launch"]);
        NSView *row = [self row:@"" info:nil key:nil width:0];
        NSView *label = BCBox(NSMakeRect(14,8,29,27),7,[BCAccent() colorWithAlphaComponent:.1]);
        NSTextField *digit = BCLabel(text,NSMakeRect(0,5,29,19),13,NSFontWeightSemibold,BCAccent());
        digit.alignment = NSTextAlignmentCenter;
        [label addSubview:digit]; [row addSubview:label];
        smallButton(@"chevron.up",@"Move earlier",52,row,^{ reorder(order,i,i-1); }).enabled = i > 0;
        smallButton(@"chevron.down",@"Move later",78,row,^{ reorder(order,i,i+1); }).enabled = i+1 < order.count;
        NSMutableArray *opts = [choices mutableCopy];
        opts[0] = @[@"",numeric && separate ? @"Each display" :
            (numeric && [name integerValue] > 5 ? @"Default · Secondary" : @"Default · Main")];
        NSPopUpButton *picker = BCPicker(NSMakeRect(116,9,215,26),opts,numeric && separate ? @"" : monitor,^(NSString *value){
            BCEdit(@"workspaces",value.length ? @[@"assign",text,value] : @[@"clear",text]);
        });
        picker.enabled = !numeric || !separate;
        picker.toolTip = monitor.length ? monitor : @"Use the default display";
        [row addSubview:picker];
        NSString *title = launch.length ? BCAppName(launch) : @"Choose launch app…";
        NSButton *b = BCButton(title,NSMakeRect(350,8,225,27),^{ launchApp(owner.window,name,launch); });
        b.toolTip = launch;
        if (launch.length) {
            NSImage *icon = [BCIcon(launch) copy]; icon.size = NSMakeSize(18,18);
            b.image = icon; b.imagePosition = NSImageLeading;
        }
        [row addSubview:b];
    }
    NSView *row = [self row:@"Named workspaces" info:@"Add a letter to enable its default shortcuts." key:@"letters" width:174];
    NSMutableArray *available = [NSMutableArray arrayWithObject:@[@"",@"Add workspace…"]];
    for (id item in addresses()) if ([item isKindOfClass:NSString.class] && ![order containsObject:item]) [available addObject:item];
    NSPopUpButton *add = BCPicker(NSMakeRect(410,14,166,26),available,@"",^(NSString *name){
        if (name.length) BCEdit(@"workspaces",@[@"assign",name,@"main"]);
    });
    add.enabled = available.count > 1;
    [row addSubview:add];
    row = [self row:@"Workspace order" info:@"Reset to numbers followed by enabled letters." key:nil width:145];
    [row addSubview:BCButton(@"Reset Order",NSMakeRect(448,14,126,28),^{ BCPost(BC_SETTINGS,@"{\"group\":\"order\"}"); })];
    if (disconnected.count) {
        [self section:@"Disconnected displays" key:nil];
        [self note:[disconnected componentsJoinedByString:@"\n"]];
    }
}
@end
