"""Push notifications (FR-11).

Every notification is stored in the database and shown in the app's
notification list, which always works. Sending it to phones through
Firebase Cloud Messaging needs a Firebase project. Until one is
configured, the push is only written to the log, and the in-app list
keeps working (NFR-09: graceful degradation).
"""
import logging

log = logging.getLogger("rentease.push")


def send_push(user, title, message):
    tokens = list(user.device_tokens.values_list("fcm_token", flat=True))
    if not tokens:
        return 0
    # Hook for FCM: send {title, message} to each token with the
    # firebase-admin package once a service account is configured.
    log.info("push to %s (%d device(s)): %s", user.email, len(tokens), title)
    return len(tokens)
