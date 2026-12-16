test {
    _ = @import("cases/walk.zig");
    _ = @import("cases/walk_order.zig");
    _ = @import("cases/scope.zig");
    _ = @import("cases/symbol.zig");
    _ = @import("cases/private_symbols.zig");
    _ = @import("cases/corpus.zig");
    _ = @import("cases/tokens.zig");
    _ = @import("cases/jsx_recovery.zig");
    _ = @import("cases/comments.zig");
    _ = @import("cases/codegen.zig");
    _ = @import("cases/diagnostic_matrix.zig");
    _ = @import("cases/ts_rules.zig");
    _ = @import("cases/ts_rules_leftovers.zig");
    _ = @import("cases/ts_rules_gating.zig");
    _ = @import("cases/for_in_write.zig");
    _ = @import("cases/ts_placement.zig");
    _ = @import("cases/ts_directives.zig");
    _ = @import("cases/recovery.zig");
    _ = @import("cases/await_identifier.zig");
    _ = @import("cases/resolve_names.zig");
    _ = @import("cases/arrow_type_suffix.zig");
    _ = @import("cases/arrow_type_suffix_wide.zig");
    _ = @import("cases/stray_else_recovery.zig");
    _ = @import("cases/split_tail_recovery.zig");
    _ = @import("cases/parameter_postorder.zig");
    _ = @import("cases/strict.zig");
}
