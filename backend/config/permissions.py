from rest_framework.permissions import BasePermission


class IsAdminRole(BasePermission):
    message = "Admin access only."

    def has_permission(self, request, view):
        u = request.user
        return bool(u and u.is_authenticated and u.is_admin_role)


class IsRenter(BasePermission):
    message = "Renter access only."

    def has_permission(self, request, view):
        u = request.user
        return bool(u and u.is_authenticated and u.role == "renter")


NEEDS_ID_CARD = "Upload photos of your government-issued ID card to continue."


class _Verified(BasePermission):
    """Right role, an ID card on file, and approved by an admin."""

    role = None
    waiting = ""

    def has_permission(self, request, view):
        u = request.user
        if not (u and u.is_authenticated and u.role == self.role):
            self.message = f"{self.role.capitalize()} access only."
            return False
        if not u.has_id_card:
            self.message = NEEDS_ID_CARD
            return False
        if not u.is_approved:
            self.message = self.waiting
            return False
        return True


class IsApprovedRenter(_Verified):
    role = "renter"
    waiting = "Your renter account is waiting for admin approval."


class IsApprovedCustomer(_Verified):
    role = "customer"
    waiting = "Your account is waiting for admin approval. You can place orders once it is approved."


class IsCustomer(BasePermission):
    message = "Customer access only."

    def has_permission(self, request, view):
        u = request.user
        return bool(u and u.is_authenticated and u.role == "customer")
