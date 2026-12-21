return {
    profile = "default",
    profiles = {
        default = {
            center = {},
            leading = { "workspaces", "scratchpads" },
            trailing = {},
            -- Profile defaults override settings.luau, so set placement here.
            workspaceBar = {
                fullWidth = false,
                height = 24.0,
                position = "belowMenuBar",
                reserveLayoutSpace = false,
            },
        },
    },
}
