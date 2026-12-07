from django.urls import path
from rest_framework.routers import DefaultRouter

from . import views

router = DefaultRouter()
router.register("orders", views.CustomerOrderViewSet, basename="order")
router.register("renter/orders", views.RenterOrderViewSet, basename="renter-order")
router.register("notifications", views.NotificationViewSet, basename="notification")

urlpatterns = [
    path("renter/dashboard/", views.RenterDashboardView.as_view(), name="renter-dashboard"),
] + router.urls
