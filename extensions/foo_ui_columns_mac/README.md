# Columns UI for macOS

This preview ports the Columns UI playlist column presets to an AppKit table. Open **View → Columns UI** for a separate player window with a playlist switcher, playback controls and an optional sidebar. The sidebar choices depend on which panels the host exposes. The component also registers a user interface module and a layout element.

## Install

In foobar2000, open **Settings → Components → +** and select `build/foo_ui_columns_mac.fb2k-component`. Restart foobar2000 if prompted. The universal binary targets macOS 12 or later. Use foobar2000 2.26.x.

## Configure

Control-click the table header to show or hide columns, add a custom heading and title-formatting expression, or remove a custom column. For example, use the heading **Disc** with the expression `[%discnumber%]`. Drag headers to reorder columns or drag their dividers to resize them. Double-click a track to play it.

To use the playlist in the main foobar2000 window, open **View → Layout** and edit a copy of your layout. Replace the `playlist` element with `columns-ui-playlist`, preserving indentation. A simple layout with the host's playlist picker and transport controls is:

```text
splitter horizontal style=thin
 splitter vertical style=thin
  playlist-picker
  columns-ui-playlist
 playback-controls
```

The Windows panel ABI, FCL layout importer, per-column style scripts, playlist grouping and inline metadata editing are outside this preview.

## Build

Run `./Scripts/build.sh` from this extension directory with Xcode selected. The default SDK location is `SDK-2026-10-01` at the suite root. Set `FB2K_SDK_PATH` to an absolute SDK path to use a different location. The build produces a universal, ad-hoc signed component in `build/foo_ui_columns_mac.fb2k-component`.

## License

This extension includes column definitions from [Columns UI](https://github.com/reupen/columns_ui/tree/ec46155d4ddc59298b5087f447eb15bf197b4d64). This port is distributed under LGPL version 3. See [COPYRIGHT](COPYRIGHT), [COPYING.LESSER](COPYING.LESSER) and [COPYING](COPYING).
