from rest_framework.permissions import BasePermission


class IsAdminRole(BasePermission):
    message = "Admin access only."

    def has_permission(self, request, view):
        u = request.user
        return bool(u and u.is_authenticated and u.is_admin_role)


class IsRegularUser(BasePermission):
    """A normal (owner / renter) account. Admins manage the platform only."""

    message = "This is for owner and renter accounts."

    def has_permission(self, request, view):
        u = request.user
        return bool(u and u.is_authenticated and not u.is_admin_role)
