from django.contrib import admin

from .models import Notification, Order, Review


@admin.register(Order)
class OrderAdmin(admin.ModelAdmin):
    list_display = ["order_number", "product", "customer", "renter", "plan", "plan_quantity",
                    "start_time", "total_amount", "status", "payment_status"]
    list_filter = ["status", "payment_status", "plan"]
    search_fields = ["order_number", "customer__email", "renter__email", "product__title"]
    raw_id_fields = ["customer", "renter", "product"]


@admin.register(Review)
class ReviewAdmin(admin.ModelAdmin):
    list_display = ["product", "customer", "rating", "created_at"]


@admin.register(Notification)
class NotificationAdmin(admin.ModelAdmin):
    list_display = ["user", "title", "is_read", "created_at"]
