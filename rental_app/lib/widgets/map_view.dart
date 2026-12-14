import 'package:material_ui/material_ui.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

/// Maps with OpenStreetMap tiles (flutter_map), no API key needed.
///
/// * [AreaMap]: where an item is. Before a booking is paid only the rough
///   area is shown as a circle; afterwards the exact pickup point.
/// * [pickLocation]: a full-screen map to choose a pickup point.
class Maps {
  Maps._();

  static const tileUrl = 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
  static const userAgent = 'com.rentalapp.rental_app';

  /// Gujrat, used when nothing better is known.
  static const fallback = LatLng(32.5742, 74.0789);

  /// Widget tests run without network: draw no tiles there.
  static bool get showTiles => !WidgetsBinding.instance.runtimeType.toString().contains('Test');
}

List<Widget> _base() => [
      if (Maps.showTiles)
        TileLayer(urlTemplate: Maps.tileUrl, userAgentPackageName: Maps.userAgent, maxZoom: 19),
    ];

Widget _attribution() => const Positioned(
      right: 4,
      bottom: 4,
      child: DecoratedBox(
        decoration: BoxDecoration(color: Color(0xCCFFFFFF), borderRadius: BorderRadius.all(Radius.circular(4))),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Text('© OpenStreetMap contributors', style: TextStyle(fontSize: 10, color: Colors.black87)),
        ),
      ),
    );

/// A small map of one place. With [exact] false a 1 km circle hides the
/// precise spot (the public coordinates are rounded too).
class AreaMap extends StatelessWidget {
  const AreaMap({super.key, required this.latitude, required this.longitude, this.exact = false, this.height = 180});

  final double latitude;
  final double longitude;
  final bool exact;
  final double height;

  @override
  Widget build(BuildContext context) {
    final point = LatLng(latitude, longitude);
    final color = Theme.of(context).colorScheme.primary;
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        height: height,
        child: Stack(
          children: [
            FlutterMap(
              options: MapOptions(
                initialCenter: point,
                initialZoom: exact ? 15 : 13,
                interactionOptions: const InteractionOptions(
                  flags: InteractiveFlag.pinchZoom | InteractiveFlag.drag | InteractiveFlag.doubleTapZoom,
                ),
              ),
              children: [
                ..._base(),
                if (exact)
                  MarkerLayer(markers: [
                    Marker(point: point, width: 40, height: 40, alignment: Alignment.topCenter,
                        child: Icon(Icons.location_on, size: 40, color: color)),
                  ])
                else
                  CircleLayer(circles: [
                    CircleMarker(point: point, radius: 1000, useRadiusInMeter: true,
                        color: color.withValues(alpha: 0.18), borderColor: color, borderStrokeWidth: 2),
                  ]),
              ],
            ),
            _attribution(),
          ],
        ),
      ),
    );
  }
}

/// Opens a map to choose a point. Returns the chosen point, or null.
Future<LatLng?> pickLocation(BuildContext context, {double? latitude, double? longitude}) {
  final start = latitude != null && longitude != null ? LatLng(latitude, longitude) : null;
  return Navigator.of(context).push<LatLng>(
    MaterialPageRoute(builder: (_) => _PickerPage(start: start), fullscreenDialog: true),
  );
}

class _PickerPage extends StatefulWidget {
  const _PickerPage({this.start});

  final LatLng? start;

  @override
  State<_PickerPage> createState() => _PickerPageState();
}

class _PickerPageState extends State<_PickerPage> {
  late LatLng? _point = widget.start;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.primary;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Pickup point'),
        actions: [
          TextButton(
            onPressed: _point == null ? null : () => Navigator.of(context).pop(_point),
            child: const Text('Use this point'),
          ),
        ],
      ),
      body: Stack(
        children: [
          FlutterMap(
            options: MapOptions(
              initialCenter: widget.start ?? Maps.fallback,
              initialZoom: widget.start == null ? 12 : 16,
              onTap: (_, p) => setState(() => _point = p),
            ),
            children: [
              ..._base(),
              if (_point != null)
                MarkerLayer(markers: [
                  Marker(point: _point!, width: 44, height: 44, alignment: Alignment.topCenter,
                      child: Icon(Icons.location_on, size: 44, color: color)),
                ]),
            ],
          ),
          Positioned(
            left: 12,
            right: 12,
            top: 12,
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(_point == null
                    ? 'Tap the map where the item is picked up. Renters only see the rough area '
                        'until they have paid.'
                    : 'Chosen: ${_point!.latitude.toStringAsFixed(5)}, ${_point!.longitude.toStringAsFixed(5)}. '
                        'Tap again to move it.'),
              ),
            ),
          ),
          _attribution(),
        ],
      ),
    );
  }
}

/// "Choose on map" for a pair of latitude / longitude text fields.
class PickOnMapButton extends StatelessWidget {
  const PickOnMapButton({super.key, required this.latitude, required this.longitude});

  final TextEditingController latitude;
  final TextEditingController longitude;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          icon: const Icon(Icons.map_outlined),
          label: const Text('Choose on map'),
          onPressed: () async {
            final p = await pickLocation(context,
                latitude: double.tryParse(latitude.text.trim()), longitude: double.tryParse(longitude.text.trim()));
            if (p == null) return;
            latitude.text = p.latitude.toStringAsFixed(6);
            longitude.text = p.longitude.toStringAsFixed(6);
          },
        ),
      );
}
