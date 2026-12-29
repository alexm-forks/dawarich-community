import 'package:dawarich/core/di/providers/core_providers.dart';
import 'package:dawarich/core/di/providers/usecase_providers.dart';
import 'package:dawarich/features/timeline/domain/models/alex_map_point.dart';
import 'package:dawarich/features/timeline/presentation/widgets/alex_point_actions_sheet.dart';
import 'package:auto_route/annotations.dart';
import 'package:dawarich/core/di/providers/viewmodel_providers.dart';
import 'package:dawarich/core/theme/app_gradients.dart';
import 'package:dawarich/features/timeline/presentation/widgets/alex_day_timeline_panel.dart';
import 'package:dawarich/shared/widgets/app_scaffold.dart';
import 'package:dawarich/shared/widgets/custom_loading_indicator.dart';
import 'package:flutter/material.dart';
import 'package:dawarich/core/shell/drawer/drawer.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_animations/flutter_map_animations.dart';
import 'package:flutter_map_location_marker/flutter_map_location_marker.dart';
import 'package:dawarich/features/timeline/presentation/models/timeline_page_viewmodel.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

@RoutePage()
final class TimelineView extends ConsumerStatefulWidget {
  const TimelineView({super.key});

  @override
  ConsumerState<TimelineView> createState() => _TimelinePageState();
}

class _TimelinePageState extends ConsumerState<TimelineView> with TickerProviderStateMixin {
  late final AnimatedMapController _animatedMapController;

  // alex-hack: CurrentLocationLayer runs its own best-accuracy GPS stream (5 s
  // fixes) that keeps going after the app is backgrounded (upstream #701).
  // Only build the layer while the app is in the foreground, so the stream is
  // cancelled when it goes to the background and restarted on return.
  late final AppLifecycleListener _lifecycleListener;
  bool _appInForeground = true;

  @override
  void initState() {
    super.initState();
    _animatedMapController = AnimatedMapController(vsync: this);
    _appInForeground = _isForeground(WidgetsBinding.instance.lifecycleState);
    _lifecycleListener = AppLifecycleListener(
      onStateChange: (state) {
        final foreground = _isForeground(state);
        if (mounted && foreground != _appInForeground) {
          setState(() => _appInForeground = foreground);
        }
      },
    );
  }

  static bool _isForeground(AppLifecycleState? state) =>
      state == null ||
      state == AppLifecycleState.resumed ||
      state == AppLifecycleState.inactive;

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final vmAsync = ref.watch(timelineViewModelProvider);

    return vmAsync.when(
      loading: () => _loadingScaffold(context, 'Preparing the map...'),
      error: (e, _) => _errorScaffold(context, e),
      data: (vm) {
        vm.setAnimatedMapController(_animatedMapController);
        return ListenableBuilder(
          listenable: vm,
          builder: (context, _) {
            if (vm.currentLocation == null) {
              return _loadingScaffold(context, 'Preparing the map...');
            }
            return _pageBase(context, vm);
          },
        );
      },
    );
  }

  Widget _loadingScaffold(BuildContext context, String message) {
    return Container(
      decoration: BoxDecoration(gradient: Theme.of(context).pageBackground),
      child: AppScaffold(
        title: "Timeline",
        titleFontSize: 20,
        appBarBackgroundColor: Colors.transparent,
        scaffoldBackgroundColor: Colors.transparent,
        drawer: CustomDrawer(),
        body: Center(child: TextLoadingIndicator(message: message)),
      ),
    );
  }

  Widget _errorScaffold(BuildContext context, Object error) {
    return Container(
      decoration: BoxDecoration(gradient: Theme.of(context).pageBackground),
      child: AppScaffold(
        title: "Timeline",
        titleFontSize: 20,
        appBarBackgroundColor: Colors.transparent,
        scaffoldBackgroundColor: Colors.transparent,
        drawer: CustomDrawer(),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Text(error.toString(), textAlign: TextAlign.center),
          ),
        ),
      ),
    );
  }

  Widget _bottomsheetContent(BuildContext context, TimelineViewModel mapModel,
      ScrollController scrollController) {
    return Container(
      decoration: BoxDecoration(
        gradient: Theme.of(context).pageBackground,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(40.0),
          topRight: Radius.circular(40.0),
        ),
        boxShadow: const [
          BoxShadow(
            color: Colors.black26,
            blurRadius: 6.0,
            offset: Offset(0, -2),
          ),
        ],
      ),
      child: Column(
        children: [
          Container(
            margin: const EdgeInsets.only(top: 8.0, bottom: 16.0),
            height: 5.0,
            width: 40.0,
            decoration: BoxDecoration(
              color: Colors.grey[400],
              borderRadius: BorderRadius.circular(10.0),
            ),
          ),
          Expanded(
            child: ListView(
              controller: scrollController,
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              children: [
                Row(
                  children: [
                    // Previous day button
                    IconButton(
                      icon: const Icon(Icons.arrow_back_ios_new),
                      onPressed: mapModel.isLoading
                          ? null
                          : () async {
                              await mapModel.loadPreviousDay();
                            },
                    ),
                    Expanded(
                      child: Center(
                        child: TextButton(
                          onPressed: mapModel.isLoading
                              ? null
                              : () {
                                  _datePicker(context, mapModel);
                                },
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                vertical: 10, horizontal: 16),
                            backgroundColor: Colors.transparent,
                            foregroundColor: Theme.of(context).primaryColor,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8.0),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                mapModel.displayDate(),
                                style: Theme.of(context).textTheme.bodyLarge,
                              ),
                              Icon(
                                Icons.arrow_drop_down,
                                color: Theme.of(context).iconTheme.color,
                                size: 20,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (!mapModel.isTodaySelected())
                      IconButton(
                        icon: const Icon(Icons.arrow_forward_ios),
                        onPressed: mapModel.isLoading
                            ? null
                            : () {
                                mapModel.loadNextDay();
                              },
                      )
                    else
                      const SizedBox(width: 48),
                  ],
                ),
                const SizedBox(height: 16),
                Container(
                  height: 1.5,
                  margin: const EdgeInsets.symmetric(horizontal: 16.0),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Colors.grey.withValues(alpha: 0.2),
                        Colors.grey.withValues(alpha: 0.6),
                        Colors.grey.withValues(alpha: 0.2),
                      ],
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                // Loading indicator or other bottom sheet content
                mapModel.isLoading
                    ? const TextLoadingIndicator(
                        message: "Loading your timeline...")
                    : const SizedBox(),
                // alex-hack: the day's places and journeys from Dawarich,
                // and for today what the phone says about right now.
                AlexDayTimelinePanel(
                  date: mapModel.selectedDate,
                  localBatch: mapModel.alexLocalBatch,
                  onFocus: (position) => mapModel.animatedMapController
                      ?.animateTo(dest: position, zoom: 16),
                ),
                const SizedBox(height: 24),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomSheet(TimelineViewModel mapModel) {
    return DraggableScrollableSheet(
      initialChildSize: 0.3,
      minChildSize: 0.15,
      maxChildSize: 0.75,
      builder: (BuildContext context, ScrollController scrollController) {
        return _bottomsheetContent(context, mapModel, scrollController);
      },
    );
  }

  Widget _mapButton({required IconData icon, required VoidCallback onTap}) {
    return Material(
      shape: const CircleBorder(),
      elevation: 2,
      color: Colors.white,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(icon, size: 20, color: Colors.black87),
        ),
      ),
    );
  }

  Future<void> _datePicker(BuildContext context, TimelineViewModel mapModel) async {
    final DateTime? pickedDate = await showDatePicker(
      context: context,
      initialDate: mapModel.selectedDate,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
    );

    if (pickedDate != null) {
      await mapModel.processNewDate(pickedDate);
    }
  }

  /// alex-hack: opens the point nearest a tap on the map (uploaded or not),
  /// to delete it.
  Future<void> _alexTapMap(TimelineViewModel mapModel, TapPosition tap) async {
    final camera = _animatedMapController.mapController.camera;
    final AlexMapPoint? point = mapModel.alexPointNear(tap.relative ?? tap.global, camera.latLngToScreenOffset);
    if (point == null) return;
    mapModel.alexSelect(point);
    final bool deleted = await showAlexPointActions(
      context,
      point: point,
      delete: () async {
        if (point.local) {
          final repo = await ref.read(pointLocalRepositoryProvider.future);
          if (await repo.alexDeleteIfNotUploaded(mapModel.userId, point.id) == 0) {
            throw StateError('it has just been uploaded; tap it again');
          }
        } else {
          await (await ref.read(dioClientProvider.future)).delete<void>('/api/v1/points/${point.id}');
        }
      },
    );
    if (!mounted) return;
    if (deleted) {
      mapModel.alexRemovePoint(point);
      ScaffoldMessenger.maybeOf(context)
        ?..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('Point deleted')));
    } else {
      mapModel.alexSelect(null);
    }
  }

  Widget _pageContent(TimelineViewModel mapModel) {

    return Stack(
      children: [
        FlutterMap(
          mapController: _animatedMapController.mapController,
          options: MapOptions(
            initialCenter: mapModel.currentLocation!,
            initialZoom: 14.0,
            onMapReady: () {
              mapModel.markMapReady();
            },
            // alex-hack: tap a point to delete it.
            onTap: (tap, _) => _alexTapMap(mapModel, tap),
          ),
          children: [
            TileLayer(
              urlTemplate:
                  'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'dev.abralabs.travel',
              maxNativeZoom: 19,
            ),
            // --- API points (historical) ---
            if (mapModel.points.isNotEmpty)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: mapModel.points,
                    strokeWidth: 6.0,
                    color: Colors.blue.withValues(alpha: 0.8),
                    borderStrokeWidth: 2.0,
                    borderColor: Colors.white.withValues(alpha: 0.7),
                  ),
                ],
              ),
            if (mapModel.points.isNotEmpty)
              MarkerLayer(
                markers: mapModel.points.map((p) {
                  return Marker(
                    point: p,
                    width: 5,
                    height: 5,
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.blue,
                        border: Border.all(color: Colors.white, width: 1),
                      ),
                    ),
                  );
                }).toList(),
              ),

            // --- Local points (live) - drawn ABOVE API points ---
            if (mapModel.localPoints.isNotEmpty)
              PolylineLayer(
                polylines: [
                  Polyline(
                    points: mapModel.localPoints,
                    strokeWidth: 6.0,
                    color: Colors.orange.withValues(alpha: 0.85),
                    borderStrokeWidth: 2.0,
                    borderColor: Colors.black.withValues(alpha: 0.5),
                  ),
                ],
              ),
            if (mapModel.localPoints.isNotEmpty)
              MarkerLayer(
                markers: mapModel.localPoints.map((p) {
                  return Marker(
                    point: p,
                    width: 6,
                    height: 6,
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.orange,
                        border: Border.all(color: Colors.black.withValues(alpha: 0.6), width: 1),
                      ),
                    ),
                  );
                }).toList(),
              ),
            // alex-hack: the point tapped, while its sheet is open.
            if (mapModel.alexSelected != null)
              MarkerLayer(
                markers: [
                  Marker(
                    point: mapModel.alexSelected!.position,
                    width: 18,
                    height: 18,
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.red,
                        border: Border.all(color: Colors.white, width: 3),
                      ),
                    ),
                  ),
                ],
              ),
          // Only show the live position marker when viewing today — on
          // historical dates it would be confusing and out-of-sync with
          // the displayed track.
          if (mapModel.isTodaySelected() && _appInForeground)
            const CurrentLocationLayer(),
          ],
        ),
        _buildBottomSheet(mapModel),
        Positioned(
          top: 16,
          right: 16,
          child: Column(
            children: [
              _mapButton(icon: Icons.add, onTap: () => mapModel.zoomIn()),
              const SizedBox(height: 8),
              _mapButton(icon: Icons.remove, onTap: () => mapModel.zoomOut()),
              const SizedBox(height: 8),
              _mapButton(
                  icon: Icons.my_location, onTap: () => mapModel.centerMap()),
            ],
          ),
        ),
      ],
    );
  }

  Widget _pageBase(BuildContext context, TimelineViewModel vm) {
    return Container(
      decoration: BoxDecoration(gradient: Theme.of(context).pageBackground),
      child: AppScaffold(
        title: "Timeline",
        titleFontSize: 20,
        appBarBackgroundColor: Colors.transparent,
        scaffoldBackgroundColor: Colors.transparent,
        drawer: CustomDrawer(),
        body: _pageContent(vm),
      ),
    );
  }


}
