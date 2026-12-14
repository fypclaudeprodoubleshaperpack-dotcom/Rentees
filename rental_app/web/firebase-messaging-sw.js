// Firebase Cloud Messaging for the web app: shows pushes while the tab is
// closed or in the background. Only used when the app is built with the
// FIREBASE_* --dart-define values (see lib/push.dart).
//
// Put the same values from your Firebase project here (Project settings >
// General > Your apps > Web app). They are public app identifiers, not secrets.
importScripts('https://www.gstatic.com/firebasejs/10.14.1/firebase-app-compat.js');
importScripts('https://www.gstatic.com/firebasejs/10.14.1/firebase-messaging-compat.js');

const config = {
  apiKey: 'REPLACE_WITH_API_KEY',
  appId: 'REPLACE_WITH_APP_ID',
  messagingSenderId: 'REPLACE_WITH_SENDER_ID',
  projectId: 'REPLACE_WITH_PROJECT_ID',
};

if (!config.apiKey.startsWith('REPLACE')) {
  firebase.initializeApp(config);
  // notifications with a title and body are shown by the browser itself
  firebase.messaging();
}
