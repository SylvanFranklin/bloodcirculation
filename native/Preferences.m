#import "Settings.h"

static NSButton *button(NSView *row, NSString *name, CGFloat width, dispatch_block_t block) {
    NSButton *b = BCButton(name,NSMakeRect(BCContent-14-width,NSMidY(row.bounds)-14,width,28),block);
    [row addSubview:b];
    return b;
}
static NSString *eventInfo(BCDict event) {
    NSString *kind = event[@"kind"];
    if ([kind isEqual:@"snapshot"]) return [NSString stringWithFormat:@"%lu windows  ·  %lu displays",
        [event[@"arrangement"][@"windows"] count],[event[@"arrangement"][@"displays"] count]];
    if ([kind isEqual:@"diff"]) return [NSString stringWithFormat:@"%lu changed windows",[event[@"changes"] count]];
    if ([kind isEqual:@"restore"]) return [NSString stringWithFormat:@"%@ requested, %@ pending",event[@"requested"],event[@"failed"]];
    if ([kind isEqual:@"anomaly"]) return BCString(event[@"anomaly"][@"kind"]);
    if ([kind isEqual:@"wrong_placement"]) return BCString(event[@"bundle_id"]);
    if ([kind isEqual:@"marked_wrong"]) return @"Saved the current arrangement for review.";
    return BCString(event[@"state"]);
}

@implementation BCPreferences (Controls)
- (void)general {
    BCDict agent = BCState[@"agent"];
    NSString *error = BCString(agent[@"last_error"]);
    BOOL on = [agent[@"automatic"] boolValue];
    if (error.length) {
        [self section:@"Needs attention" key:nil];
        [self note:error];
    }
    [self section:@"Window management" key:nil];
    NSView *row = [self row:@"Automatic tiling" info:@"Pausing brings parked windows back on screen." key:@"tiling" width:70];
    BCSwitch(row,on,^(BOOL enabled){ (void)enabled; BCToggleTiling(); }).enabled = ![BCState[@"status"][@"busy"] boolValue];
    if (![agent[@"accessibility"] boolValue]) {
        row = [self row:@"Accessibility" info:@"Allow window management in System Settings." key:@"accessibility" width:155];
        button(row,@"Open Settings…",134,^{ BCCommand(@"open-accessibility"); });
    }
    [self toggle:@"Pause on built-in display" info:@"Pause when the laptop is the only connected display." key:@"pause_on_builtin_display"];
    [self choice:@"Mouse follows focus" info:@"Move the pointer after keyboard and CLI actions." key:@"mouse_follows_focus"
          options:@[@"off",@[@"display",@"Across displays"],@[@"window",@"To window"]]];
    NSString *login = agent[@"launch_at_login"];
    row = [self row:@"Launch at login" info:[login isEqual:@"unavailable"] ? @"Available in the installed app." : nil key:@"login" width:120];
    if ([login isEqual:@"requires-approval"]) button(row,@"Approve…",108,^{ BCCommand(@"toggle-launch-at-login"); });
    else BCSwitch(row,[login isEqual:@"enabled"],^(BOOL enabled){ (void)enabled; BCCommand(@"toggle-launch-at-login"); }).enabled =
            ![login isEqual:@"unavailable"];
    [self section:@"Appearance" key:nil];
    [self choice:@"Menu bar icon" info:nil key:@"menu_bar_icon" options:@[@"full",@"compact",@"off"]];
    [self toggle:@"Workspace HUD" info:@"Show a brief overview when switching workspaces." key:@"hud"];
    if ([BCPref(@"hud") boolValue]) {
        [self choice:@"HUD style" info:nil key:@"hud_style" options:@[@"icons",@"layouts"]];
        [self choice:@"HUD position" info:nil key:@"hud_position" options:@[@"bottom",@"top"]];
    }
    [self section:@"Trackpad" key:@"trackpad"];
    [self toggle:@"Swipe to switch" info:@"Swipe horizontally to change workspaces on this display." key:@"trackpad_swipe"];
    if ([BCPref(@"trackpad_swipe") boolValue]) {
        [self choice:@"Fingers" info:nil key:@"trackpad_swipe_fingers" options:@[@[@3,@"Three"],@[@4,@"Four"]]];
        [self number:@"Travel threshold" info:@"Use 3–40% of the trackpad width." key:@"trackpad_swipe_threshold"];
        [self toggle:@"Suppress scrolling during swipes" info:nil key:@"trackpad_swipe_suppress_scroll"];
    }
    [self section:@"App" key:nil];
    row = [self row:@"Setup tour" info:nil key:@"setup_tour" width:90];
    button(row,@"Run",76,^{ BCShowSettings(@"setup",nil); });
    row = [self row:@"Configuration" info:BCState[@"config_path"] key:@"config" width:140];
    button(row,@"Show in Finder",123,^{ BCShowFile(BCState[@"config_path"]); });
    [self choice:@"Update channel" info:nil key:@"update_channel" options:@[@"stable",@"dev"]];
    row = [self row:@"Updates" info:[agent[@"update"] isEqual:@"source-build"] ? @"Local build" : BCString(agent[@"update"])
                key:@"updates" width:180];
    button(row,@"Check for Updates…",164,^{ BCCommand(@"check-for-updates"); });
    row = [self row:@"Quit bloodcirculation" info:@"Restore parked windows before exiting." key:@"quit" width:225];
    button(row,@"Quit",62,^{ [NSApp terminate:nil]; });
    if (on) [row addSubview:BCButton(@"Pause & restore",NSMakeRect(BCContent-218,14,137,28),^{ BCCommand(@"pause"); })];
}
- (void)layout {
    [self section:@"Placement" key:@"layout"];
    [self choice:@"Layout" info:@"Dwindle nests splits. Columns creates equal strips." key:@"layout" options:@[@"dwindle",@"columns"]];
    [self toggle:@"Float new windows" info:@"Explicit rules still take priority." key:@"float_new_windows"];
    [self section:@"Window gaps" key:@"gaps"];
    NSView *row = [self row:@"All gaps" info:@"Adjust the inner and outer gaps together." key:nil width:260];
    NSInteger inner = [BCPref(@"gaps.inner") integerValue];
    NSSlider *slider = [NSSlider sliderWithValue:inner minValue:0 maxValue:48 target:nil action:NULL];
    slider.frame = NSMakeRect(BCContent-236,16,173,24);
    slider.continuous = NO;
    [slider setAccessibilityLabel:@"All window gaps"];
    BCAction(slider,^(NSSlider *s){ BCEdit(@"gaps",@[@(lround(s.doubleValue)).stringValue]); });
    [row addSubview:slider];
    BOOL mixed = NO;
    for (NSString *edge in @[@"top",@"bottom",@"left",@"right"]) if ([BCState[@"prefs"][@"gaps"][edge] integerValue] != inner) mixed = YES;
    NSString *text = mixed ? @"Mixed" : [NSString stringWithFormat:@"%ld pt",(long)inner];
    [row addSubview:BCLabel(text,NSMakeRect(BCContent-54,20,48,18),11,NSFontWeightMedium,NSColor.secondaryLabelColor)];
    [self number:@"Between windows" info:@"0–48 pt" key:@"gaps.inner"];
    row = [self row:@"Screen edges" info:@"0–128 pt. Individual edge values take priority." key:@"gaps.outer" width:85];
    BCField(row,76,[BCState[@"outer"] description],@"Outer gap",^(NSString *value){ BCChange(@"gaps.outer",value); });
    for (NSString *key in @[@"top",@"bottom",@"left",@"right"]) {
        NSString *path = [@"gaps." stringByAppendingString:key];
        row = [self row:key.capitalizedString info:nil key:path width:185];
        BCField(row,76,[BCPref(path) description],key.capitalizedString,^(NSString *value){ BCChange(path,value); });
        [row addSubview:BCButton(@"Inherit",NSMakeRect(BCContent-177,8,80,27),^{ BCEdit(@"config",@[@"reset",path]); })];
    }
    [self section:@"Wide displays" key:@"max_width"];
    [self number:@"Maximum width" info:nil key:@"single_window_max_width"];
    [self number:@"Maximum height" info:nil key:@"single_window_max_height"];
    self.anchors[@"single_window_height"] = self.anchors[@"single_window_max_height"];
    [self note:@"Center a lone window or fullscreen stack within these limits. Use 320–16,384 pt on each axis, or 0 to remove the limit."];
}
- (void)experiments {
    [self section:@"Workspace controls" key:nil];
    [self toggle:@"Scratchpad" info:@"Hide a window and summon it on the current workspace." key:@"labs.scratchpad"];
    [self toggle:@"Command-Tab switcher" info:@"Switch between individual windows across every workspace." key:@"labs.command_tab"];
    [self toggle:@"Swipe scrub" info:@"Preview several workspaces before lifting your fingers." key:@"labs.swipe_scrub"];
    [self toggle:@"Window overlay" info:@"Hold the shortcut modifier and Shift for window controls." key:@"labs.window_overlay"];
    [self section:@"Focus" key:nil];
    [self toggle:@"Focus follows mouse" info:@"Rest the pointer over a tile for 120 ms to focus it." key:@"labs.focus_follows_mouse"];
    [self toggle:@"Focus border" info:@"Outline the focused window." key:@"labs.focus_border"];
    [self toggle:@"Dim inactive displays" info:@"Add a subtle shade to the other displays." key:@"labs.dim_inactive_displays"];
    [self section:@"Diagnostics" key:nil];
    [self toggle:@"Activity" info:@"Show a timeline of recent layout changes in the sidebar." key:@"labs.activity"];
    NSView *row = [self row:@"Playground" info:@"Inspect examples without moving any windows." key:@"playground" width:87];
    button(row,@"Open",75,^{ BCShowSettings(@"playground",nil); });
}
- (void)activity {
    [self section:@"Current session" key:@"doctor"];
    NSString *summary = [NSString stringWithFormat:@"%lu windows  ·  %@ parked  ·  %@ failed writes",
        [BCState[@"clients"] count],BCState[@"parked"],BCState[@"failures"]];
    NSView *row = [self row:@"Arrangement" info:summary key:nil width:176];
    button(row,@"Mark as wrong",140,^{ BCCommand(@"wrong"); });
    [self section:@"Recent events" key:@"journal"];
    NSDateFormatter *clock = [NSDateFormatter new]; clock.dateFormat = @"HH:mm:ss";
    NSUInteger count = 0;
    for (NSString *line in [BCState[@"recent"] reverseObjectEnumerator]) {
        BCDict event = BCParse(line);
        if (!event) continue;
        NSString *title = [BCString(event[@"kind"]) stringByReplacingOccurrencesOfString:@"_" withString:@" "].capitalizedString;
        NSString *time = [clock stringFromDate:[NSDate dateWithTimeIntervalSince1970:[event[@"t"] doubleValue]/1000]];
        row = [self row:title info:eventInfo(event) key:nil width:88];
        [row addSubview:BCLabel(time,NSMakeRect(BCContent-81,NSMidY(row.bounds)-8,72,17),12,NSFontWeightRegular,NSColor.secondaryLabelColor)];
        if (++count == 80) break;
    }
    if (!count) [self note:@"No events yet. Changes will appear here as you work."];
}
- (void)playground {
    [self section:@"Interface previews" key:nil];
    for (NSArray *info in @[@[@"hud",@"Workspace HUD",@"App icons grouped by workspace."],
                           @[@"hud-layouts",@"Layout HUD",@"Tile previews with each app in place."],
                           @[@"overlay",@"Window overlay",@"Controls for a single window."],
                           @[@"switcher",@"Desk switcher",@"The app row and workspace map."],
                           @[@"arrange",@"Suggested arrangement",@"Preview a first-run layout."]]) {
        NSView *row = [self row:info[1] info:info[2] key:info[0] width:120];
        button(row,@"Preview",96,^{
            NSTask *process = [NSTask new];
            // Launch previews through the CLI, never as another live agent.
            NSString *bundle = NSBundle.mainBundle.bundlePath;
            process.executableURL = [bundle.pathExtension isEqual:@"app"]
                ? [NSURL fileURLWithPath:[bundle stringByAppendingPathComponent:@"Contents/MacOS/bloodcirculation"]]
                : NSBundle.mainBundle.executableURL;
            process.arguments = @[@"--playground",info[0]];
            [process launchAndReturnError:nil];
        });
    }
    [self note:@"Each preview runs in a separate process with example data. Your desktop and configuration stay unchanged."];
}
@end
