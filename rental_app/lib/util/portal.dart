/// Which front end this copy of the app was opened as.
///
/// On the web, `run.ps1` serves the same app at two addresses:
/// `?portal=app` (owners and renters) and `?portal=admin`. Each address is
/// its own website to the browser, so you can be logged in as a user and
/// as the admin at the same time. On Android [portal] is null.
enum Portal {
  app('RentEase', 'Rent what you need, earn from what you own', 'renter@demo.test'),
  admin('Admin dashboard', 'Moderate listings, users, reports and disputes', 'admin@demo.test');

  const Portal(this.title, this.subtitle, this.demoEmail);
  final String title;
  final String subtitle;
  final String demoEmail;
}

final Portal? portal = () {
  final name = Uri.base.queryParameters['portal'];
  for (final p in Portal.values) {
    if (p.name == name) return p;
  }
  return null;
}();

/// Local demo builds only (`--dart-define=DEMO_LOGINS=true`, set by run.ps1):
/// the login form starts filled in with the portal's sample account.
/// Never set it for a real release.
const demoLogins = bool.fromEnvironment('DEMO_LOGINS');
const demoPassword = 'Demo-pass-2026';
