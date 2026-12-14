from django.contrib import admin

from .models import (
    AuditLog, Booking, ConditionReport, Dispute, EarningsEntry, Notification, Payment, PaymentEvent,
    Report, Review, SystemSetting,
)


class PaymentInline(admin.TabularInline):
    model = Payment
    extra = 0


class ConditionInline(admin.TabularInline):
    model = ConditionReport
    extra = 0


@admin.register(Booking)
class BookingAdmin(admin.ModelAdmin):
    list_display = ["reference", "listing", "renter", "start_time", "end_time", "total_amount", "status"]
    list_filter = ["status"]
    search_fields = ["listing__title", "renter__email"]
    raw_id_fields = ["listing", "renter", "cancelled_by"]
    inlines = [PaymentInline, ConditionInline]


@admin.register(Payment)
class PaymentAdmin(admin.ModelAdmin):
    list_display = ["receipt_no", "booking", "kind", "amount", "status", "created_at"]
    list_filter = ["kind", "status"]


@admin.register(SystemSetting)
class SystemSettingAdmin(admin.ModelAdmin):
    list_display = ["key", "value", "updated_by", "updated_at"]


for m in (PaymentEvent, EarningsEntry, Review, Report, Dispute, Notification, AuditLog):
    admin.site.register(m)
