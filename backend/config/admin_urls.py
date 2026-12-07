"""Everything under /api/admin/ — admin role only."""
from django.urls import path
from rest_framework.routers import DefaultRouter

from accounts.views import AdminUserViewSet
from catalog.views import AdminCategoryViewSet, AdminProductViewSet
from rentals.views import AdminDashboardView, AdminOrderViewSet, AdminReviewViewSet

router = DefaultRouter()
router.register("users", AdminUserViewSet, basename="admin-user")
router.register("categories", AdminCategoryViewSet, basename="admin-category")
router.register("products", AdminProductViewSet, basename="admin-product")
router.register("orders", AdminOrderViewSet, basename="admin-order")
router.register("reviews", AdminReviewViewSet, basename="admin-review")

urlpatterns = [
    path("dashboard/", AdminDashboardView.as_view(), name="admin-dashboard"),
] + router.urls
