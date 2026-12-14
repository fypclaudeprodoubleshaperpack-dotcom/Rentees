from django.contrib import admin
from django.contrib.auth.admin import UserAdmin as BaseUserAdmin

from .models import Address, DeviceToken, User


@admin.register(User)
class UserAdmin(BaseUserAdmin):
    ordering = ["-date_joined"]
    list_display = ["email", "full_name", "phone", "role", "status", "avg_rating", "date_joined"]
    list_filter = ["role", "status"]
    search_fields = ["email", "full_name", "phone"]
    readonly_fields = ["avg_rating", "review_count", "last_login", "date_joined"]
    fieldsets = (
        (None, {"fields": ("email", "password")}),
        ("Profile", {"fields": ("full_name", "phone", "photo", "avg_rating", "review_count")}),
        ("Access", {"fields": ("role", "status", "is_staff", "is_superuser")}),
        ("Dates", {"fields": ("last_login", "date_joined")}),
    )
    add_fieldsets = (
        (None, {"classes": ("wide",), "fields": ("email", "full_name", "phone", "role", "password1", "password2")}),
    )


admin.site.register(Address)
admin.site.register(DeviceToken)
