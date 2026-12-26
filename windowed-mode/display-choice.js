// The launch window. Takes the current choices as KEY=VALUE arguments, and prints "play"
// or "cancel" followed by the selected choices as KEY=VALUE lines. display-choice.sh
// lists the keys and their values, and saves them.
ObjC.import('AppKit');

const kSizes = ['640x480', '800x600', '1024x768'];
const kScales = [1, 2, 3, 4];
const kStyles = [['light', 'Light'],
                 ['smooth', 'Smooth CRT (softer pixels)'],
                 ['accurate', 'Period accurate (15-inch PC monitor)'],
                 ['medium', 'Medium'],
                 ['strong', 'Strong (arcade or TV look)']];

// Layout, in points. The menus start at kMenuLeft; their labels end just before it.
const kWidth = 440, kMenuLeft = 100, kLabelGap = 6;
const kRadioHeight = 34, kRowHeight = 32;

let ui = {};      // the controls
let scales = {};  // the multiplier last used with each resolution

function selectedSize() { return kSizes[ui.sizeMenu.indexOfSelectedItem]; }
function isWindowed() { return Number(ui.windowed.state) === 1; }
function hasScanlines() { return Number(ui.scanlines.state) === 1; }
function isFast() { return Number(ui.fast.state) === 1; }

// Lists the final window size of every multiplier for the selected resolution, and
// selects the one last used with it. A window too big for the screen opens at the
// biggest multiplier that fits (KeepWindowSize in ShandalarWindowed.cc).
function fillScaleMenu() {
  const [width, height] = selectedSize().split('x');
  ui.scaleMenu.removeAllItems;
  for (const n of kScales) {
    ui.scaleMenu.addItemWithTitle(`${n}x  (${n * width} x ${n * height})`);
  }
  ui.scaleMenu.selectItemAtIndex(kScales.indexOf(scales[selectedSize()]));
}

// Places the rows from top to bottom, each a label (or none) and a control. Full screen
// has no resolution, multiplier or Fast mode.
function arrange() {
  const windowRows = [[ui.sizeLabel, ui.sizeMenu], [ui.scaleLabel, ui.scaleMenu]];
  const fastRow = [null, ui.fast];
  for (const control of windowRows.concat([fastRow]).flat()) {
    if (control) control.hidden = !isWindowed();
  }
  const rows = (isWindowed() ? windowRows : []).concat([[ui.scanlines, ui.styleMenu]],
                                                         isWindowed() ? [fastRow] : []);

  let y = kRadioHeight + rows.length * kRowHeight;
  ui.view.setFrameSize($.NSMakeSize(kWidth, y));
  ui.fullscreen.setFrameOrigin($.NSMakePoint(kMenuLeft + 2, y - 24));
  ui.windowed.setFrameOrigin($.NSMakePoint(kMenuLeft + 114, y - 24));
  y -= kRadioHeight;
  for (const [label, menu] of rows) {
    y -= kRowHeight;
    // Fast mode's checkbox lines up with the Scanlines checkbox above it.
    const left = menu === ui.fast ? ui.scanlines.frame.origin.x : kMenuLeft;
    menu.setFrameOrigin($.NSMakePoint(left, y + 4));
    if (label) label.setFrameOrigin(
        $.NSMakePoint(kMenuLeft - kLabelGap - label.frame.size.width, y + 8));
  }
  ui.alert.layout;
}

// What the controls do when clicked.
function action(implementation) { return { types: ['void', ['id']], implementation }; }
ObjC.registerSubclass({
  name: 'ShandalarActions',
  methods: {
    'modeChanged:': action(() => arrange()),
    'sizeChanged:': action(() => fillScaleMenu()),
    'scaleChanged:': action(() => {
      scales[selectedSize()] = kScales[ui.scaleMenu.indexOfSelectedItem];
    }),
    'scanlinesChanged:': action(() => { ui.styleMenu.enabled = hasScanlines(); }),
    'fastChanged:': action(() => {}),
  },
});

function addControls(choices) {
  const actions = $.ShandalarActions.alloc.init;
  ui.view = $.NSView.alloc.initWithFrame($.NSMakeRect(0, 0, kWidth, 0));
  function add(control) {
    ui.view.addSubview(control);
    return control;
  }
  function addLabel(words) {
    const label = add($.NSTextField.labelWithString(words));
    label.alignment = $.NSTextAlignmentRight;
    label.frame = $.NSMakeRect(0, 0, kMenuLeft - kLabelGap, 18);
    return label;
  }
  function addMenu(titles, selected, name) {
    const frame = $.NSMakeRect(0, 0, kWidth - kMenuLeft, 26);
    const menu = add($.NSPopUpButton.alloc.initWithFramePullsDown(frame, false));
    titles.forEach(title => menu.addItemWithTitle(title));
    menu.selectItemAtIndex(selected);
    if (name) {
      menu.target = actions;
      menu.action = name;
    }
    return menu;
  }

  // Radio buttons with the same action switch each other off.
  ui.fullscreen = add($.NSButton.radioButtonWithTitleTargetAction(
      'Full screen', actions, 'modeChanged:'));
  ui.windowed = add($.NSButton.radioButtonWithTitleTargetAction(
      'Windowed', actions, 'modeChanged:'));
  (choices.mode === 'windowed' ? ui.windowed : ui.fullscreen).state = 1;

  ui.sizeLabel = addLabel('Resolution:');
  ui.sizeMenu = addMenu(kSizes.map(size => size.replace('x', ' x ')),
                        kSizes.indexOf(choices.size), 'sizeChanged:');
  ui.scaleLabel = addLabel('Multiplier:');
  ui.scaleMenu = addMenu([], -1, 'scaleChanged:');
  fillScaleMenu();

  ui.scanlines = add($.NSButton.checkboxWithTitleTargetAction(
      'Scanlines:', actions, 'scanlinesChanged:'));
  ui.scanlines.state = choices.scanlines === 'on' ? 1 : 0;
  ui.styleMenu = addMenu(kStyles.map(([, title]) => title),
                         kStyles.findIndex(([style]) => style === choices.style));
  ui.styleMenu.enabled = hasScanlines();

  ui.fast = add($.NSButton.checkboxWithTitleTargetAction(
      'Fast mode (experimental, may have some issues)', actions, 'fastChanged:'));
  ui.fast.state = choices.fast === 'on' ? 1 : 0;
}

function run(argv) {
  const choices = {};
  for (const argument of argv) {
    const at = argument.indexOf('=');
    choices[argument.slice(0, at)] = argument.slice(at + 1);
  }
  for (const entry of choices.scales.split(',')) {  // such as "800x600 2"
    const [size, scale] = entry.split(' ');
    scales[size] = Number(scale);
  }

  const app = $.NSApplication.sharedApplication;
  app.setActivationPolicy($.NSApplicationActivationPolicyAccessory);
  addControls(choices);
  const alert = ui.alert = $.NSAlert.alloc.init;
  alert.messageText = 'Play Shandalar';
  alert.icon = $.NSWorkspace.sharedWorkspace.iconForFile(choices.app);
  alert.addButtonWithTitle('Play');
  alert.addButtonWithTitle('Cancel');
  alert.accessoryView = ui.view;
  arrange();
  alert.window.level = $.NSFloatingWindowLevel;
  app.activateIgnoringOtherApps(true);
  const play = Number(alert.runModal) === Number($.NSAlertFirstButtonReturn);

  return [play ? 'play' : 'cancel',
          'mode=' + (isWindowed() ? 'windowed' : 'fullscreen'),
          'size=' + selectedSize(),
          'scales=' + kSizes.map(size => `${size} ${scales[size]}`).join(','),
          'scanlines=' + (hasScanlines() ? 'on' : 'off'),
          'style=' + kStyles[ui.styleMenu.indexOfSelectedItem][0],
          'fast=' + (isFast() ? 'on' : 'off')].join('\n');
}
