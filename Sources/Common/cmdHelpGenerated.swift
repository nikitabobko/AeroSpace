// FILE IS GENERATED FROM docs/aerospace-*.adoc files
// TO REGENERATE THE FILE RUN generate.sh

let balance_sizes_help_generated = """
    USAGE: balance-sizes [-h|--help] [--workspace <workspace>]
    """
let close_all_windows_but_current_help_generated = """
    USAGE: close-all-windows-but-current [-h|--help] [--quit-if-last-window]
    """
let close_help_generated = """
    USAGE: close [-h|--help] [--quit-if-last-window] [--window-id <window-id>|--window-id-native <window-id-native>]
    """
let config_help_generated = """
    USAGE: config [-h|--help] --get <name> [--json] [--keys]
       OR: config [-h|--help] --major-keys
       OR: config [-h|--help] --all-keys
       OR: config [-h|--help] --config-path
    """
let debug_windows_help_generated = """
    USAGE: debug-windows [-h|--help] [--window-id <window-id>|--window-id-native <window-id-native>]
    """
let echo_help_generated = """
    USAGE: echo [-h|--help] [--stderr] [--window-id <window-id>|--window-id-native <window-id-native>] -- <string>...
    """
let enable_help_generated = """
    USAGE: enable [-h|--help] toggle
       OR: enable [-h|--help] on [--fail-if-noop]
       OR: enable [-h|--help] off [--fail-if-noop]
    """
let eval_help_generated = """
    USAGE: eval [-h|--help] [--stdin] [--] <aerospace-shell-expr>
    """
let exec_and_forget_help_generated = """
    USAGE: exec-and-forget <bash-script>
    """
let false_help_generated = """
    USAGE: false [-h|--help]
    """
let flatten_workspace_tree_help_generated = """
    USAGE: flatten-workspace-tree [-h|--help] [--workspace <workspace>]
    """
let focus_back_and_forth_help_generated = """
    USAGE: focus-back-and-forth [-h|--help]
    """
let focus_monitor_help_generated = """
    USAGE: focus-monitor [-h|--help] [--wrap-around] (left|down|up|right)
       OR: focus-monitor [-h|--help] [--wrap-around] (next|prev)
       OR: focus-monitor [-h|--help] [--] <monitor-pattern>...
    """
let focus_help_generated = """
    USAGE: focus [-h|--help] [--ignore-floating] [--wrap-around]
                 [--boundaries <boundary>] [--boundaries-action <action>]
                 [--fail-if-fullscreen] [--fail-if-macos-native-fullscreen]
                 (left|down|up|right)
       OR: focus [-h|--help] [--ignore-floating] [--wrap-around]
                 [--boundaries <boundary>] [--boundaries-action <action>]
                 (dfs-next|dfs-prev)
       OR: focus [-h|--help] --window-id <window-id>
       OR: focus [-h|--help] --window-id-native <window-id-native>
       OR: focus [-h|--help] --dfs-index <dfs-index>
    """
let fullscreen_help_generated = """
    USAGE: fullscreen [-h|--help]     [--window-id <window-id>|--window-id-native <window-id-native>] [--no-outer-gaps]
       OR: fullscreen [-h|--help] on  [--window-id <window-id>|--window-id-native <window-id-native>] [--no-outer-gaps] [--fail-if-noop]
       OR: fullscreen [-h|--help] off [--window-id <window-id>|--window-id-native <window-id-native>] [--fail-if-noop]
    """
let join_with_help_generated = """
    USAGE: join-with [-h|--help] [--window-id <window-id>|--window-id-native <window-id-native>] (left|down|up|right)
    """
let layout_help_generated = """
    USAGE: layout [-h|--help] [--window-id <window-id>|--window-id-native <window-id-native>|--workspace <workspace>]
                  [--root] [--fail-if-noop]
                  (<target-layout>)...
       OR: layout [-h|--help] --for-next-detected-window (tiling|floating)
    """
let list_apps_help_generated = """
    USAGE: list-apps [-h|--help] [--macos-native-hidden [no]] [--format <output-format>] [--count] [--json]
    """
let list_exec_env_vars_help_generated = """
    USAGE: list-exec-env-vars [-h|--help]
    """
let list_modes_help_generated = """
    USAGE: list-modes [-h|--help] [--current] [--count] [--json]
    """
let list_monitors_help_generated = """
    USAGE: list-monitors [-h|--help] [--focused [no]] [--mouse [no]] [--format <output-format>] [--count] [--json]
    """
let list_windows_help_generated = """
    USAGE: list-windows [-h|--help] (--workspace <workspace>...|--monitor <monitor>...)
                        [--monitor <monitor>...] [--workspace <workspace>...]
                        [--pid <pid>] [--app-bundle-id <app-bundle-id>] [--format <output-format>]
                        [--count] [--json]
       OR: list-windows [-h|--help] --all [--format <output-format>] [--count] [--json]
       OR: list-windows [-h|--help] --focused [--format <output-format>] [--count] [--json]
    """
let list_workspaces_help_generated = """
    USAGE: list-workspaces [-h|--help] --monitor <monitor>... [--visible [no]] [--empty [no]] [--format <output-format>] [--count] [--json]
       OR: list-workspaces [-h|--help] --all [--format <output-format>] [--count] [--json]
       OR: list-workspaces [-h|--help] --focused [--format <output-format>] [--count] [--json]
    """
let macos_native_fullscreen_help_generated = """
    USAGE: macos-native-fullscreen [-h|--help] [--window-id <window-id>|--window-id-native <window-id-native>]
       OR: macos-native-fullscreen [-h|--help] [--window-id <window-id>|--window-id-native <window-id-native>] [--fail-if-noop] on
       OR: macos-native-fullscreen [-h|--help] [--window-id <window-id>|--window-id-native <window-id-native>] [--fail-if-noop] off
    """
let macos_native_minimize_help_generated = """
    USAGE: macos-native-minimize [-h|--help] [--window-id <window-id>|--window-id-native <window-id-native>]
    """
let mode_help_generated = """
    USAGE: mode [-h|--help] [--] <binding-mode>
    """
let move_mouse_help_generated = """
    USAGE: move-mouse [-h|--help] [--fail-if-noop] <mouse-position>
    """
let move_node_to_monitor_help_generated = """
    USAGE: move-node-to-monitor [-h|--help] [--window-id <window-id>|--window-id-native <window-id-native>] [--focus-follows-window]
                                [--wrap-around] (left|down|up|right|next|prev)
       OR: move-node-to-monitor [-h|--help] [--window-id <window-id>|--window-id-native <window-id-native>] [--focus-follows-window]
                                [--fail-if-noop] [--] <monitor-pattern>...
    """
let move_node_to_workspace_help_generated = """
    USAGE: move-node-to-workspace [-h|--help] [--focus-follows-window] [--wrap-around]
                                  [--stdin|--no-stdin]
                                  (next|prev)
       OR: move-node-to-workspace [-h|--help] [--focus-follows-window] [--fail-if-noop]
                                  [--window-id <window-id>|--window-id-native <window-id-native>] [--] <workspace-name>
    """
let move_workspace_to_monitor_help_generated = """
    USAGE: move-workspace-to-monitor [-h|--help] [--workspace <workspace>] [--wrap-around] (left|down|up|right)
       OR: move-workspace-to-monitor [-h|--help] [--workspace <workspace>] [--wrap-around] (next|prev)
       OR: move-workspace-to-monitor [-h|--help] [--workspace <workspace>] [--] <monitor-pattern>...
    """
let move_help_generated = """
    USAGE: move [-h|--help] [--window-id <window-id>|--window-id-native <window-id-native>] [--boundaries <boundary>]
                [--boundaries-action <boundary-action>] [--fail-if-fullscreen]
                [--fail-if-macos-native-fullscreen] (left|down|up|right)
    """
let quit_server_help_generated = """
    USAGE: quit-server [-h|--help]
    """
let reload_config_help_generated = """
    USAGE: reload-config [-h|--help] [--no-gui] [--dry-run] [--warnings-as-errors]
    """
let resize_help_generated = """
    USAGE: resize [-h|--help] [--window-id <window-id>|--window-id-native <window-id-native>] (smart|smart-opposite|width|height) [+|-]<number>
    """
let run_callback_help_generated = """
    USAGE: run-callback [-h|--help] [--for-every-window|--window-id <window-id>|--window-id-native <window-id-native>] on-window-detected
       OR: run-callback [-h|--help] (on-focus-changed|on-focused-monitor-changed)
    """
let split_help_generated = """
    USAGE: split [-h|--help] [--window-id <window-id>|--window-id-native <window-id-native>] (horizontal|vertical|opposite)
    """
let subscribe_help_generated = """
    USAGE: subscribe [-h|--help] [--all] [--no-send-initial] [<event>...]
    """
let summon_workspace_help_generated = """
    USAGE: summon-workspace [-h|--help] [--fail-if-noop] [--] <workspace>
    """
let swap_help_generated = """
    USAGE: swap [-h|--help] [--window-id <window-id>|--window-id-native <window-id-native>] [--swap-focus]
                [--wrap-around] (left|down|up|right|dfs-next|dfs-prev)
    """
let test_not_help_generated = """
    USAGE: test-not [-h|--help] <lhs> = <rhs>
       OR: test-not [-h|--help] <lhs> ~= <rhs>
    """
let test_help_generated = """
    USAGE: test [-h|--help] <lhs> = <rhs>
       OR: test [-h|--help] <lhs> ~= <rhs>
    """
let trigger_binding_help_generated = """
    USAGE: trigger-binding [-h|--help] --mode <mode-id> [--] <binding>
    """
let true_help_generated = """
    USAGE: true [-h|--help]
    """
let volume_help_generated = """
    USAGE: volume [-h|--help] (up|down) [--no-gui]
       OR: volume [-h|--help] (mute-toggle|mute-off|mute-on) [--no-gui]
       OR: volume [-h|--help] set <number> [--no-gui]
    """
let workspace_back_and_forth_help_generated = """
    USAGE: workspace-back-and-forth [-h|--help]
    """
let workspace_help_generated = """
    USAGE: workspace [-h|--help] [--auto-back-and-forth] [--fail-if-noop] [--] <workspace-name>
       OR: workspace [-h|--help] [--wrap-around] [--stdin|--no-stdin] (next|prev)
    """
