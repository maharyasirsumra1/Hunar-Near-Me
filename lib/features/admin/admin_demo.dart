library;

/// Admin modules show live records only. When the backend is not
/// connected, or a list cannot be loaded, they show the clean
/// empty / sign-in state from admin_core.dart instead of any
/// placeholder rows.
export 'admin_core.dart' show AdminDashboardData, AdminEmptyState, AdminNotice;
