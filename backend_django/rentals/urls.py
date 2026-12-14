from django.urls import path
from rest_framework.routers import DefaultRouter

from accounts.views import PublicProfileView

from . import views

router = DefaultRouter()
router.register("bookings", views.BookingViewSet, basename="booking")
router.register("payments", views.PaymentViewSet, basename="payment")
router.register("notifications", views.NotificationViewSet, basename="notification")
router.register("reports", views.ReportViewSet, basename="report")

urlpatterns = [
    path("payments/sandbox/<str:session_id>/", views.SandboxCheckoutView.as_view(), name="sandbox-checkout"),
    path("payments/webhook/", views.PaymentWebhookView.as_view(), name="payment-webhook"),
    path("earnings/", views.EarningsView.as_view(), name="earnings"),
    path("users/<uuid:pk>/", PublicProfileView.as_view(), name="public-profile"),
    path("users/<uuid:pk>/reviews/", views.UserReviewsView.as_view(), name="user-reviews"),
] + router.urls
