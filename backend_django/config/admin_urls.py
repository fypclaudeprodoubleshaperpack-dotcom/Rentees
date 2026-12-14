"""Everything under /api/admin/ (admin role only)."""
from django.urls import path
from rest_framework.routers import DefaultRouter

from accounts.views import AdminUserViewSet
from catalog.views import AdminCategoryViewSet, AdminListingViewSet, AdminProhibitedItemViewSet
from rentals import views as r

router = DefaultRouter()
router.register("users", AdminUserViewSet, basename="admin-user")
router.register("listings", AdminListingViewSet, basename="admin-listing")
router.register("categories", AdminCategoryViewSet, basename="admin-category")
router.register("prohibited-items", AdminProhibitedItemViewSet, basename="admin-prohibited")
router.register("bookings", r.AdminBookingViewSet, basename="admin-booking")
router.register("payments", r.AdminPaymentViewSet, basename="admin-payment")
router.register("reports", r.AdminReportViewSet, basename="admin-report")
router.register("disputes", r.AdminDisputeViewSet, basename="admin-dispute")
router.register("audit-logs", r.AdminAuditLogViewSet, basename="admin-audit")

urlpatterns = [
    path("stats/", r.AdminStatsView.as_view(), name="admin-stats"),
    path("settings/", r.AdminSettingsView.as_view(), name="admin-settings"),
] + router.urls
