import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

void main() {
  runApp(const InductiveChargerApp());
}

class InductiveChargerApp extends StatelessWidget {
  const InductiveChargerApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Inductive EV Charging',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        primarySwatch: Colors.teal,
        scaffoldBackgroundColor: const Color(0xFF0A1628),
        cardTheme: const CardThemeData(
          color: Color(0xFF1A2A44),
          elevation: 8,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(16))),
        ),
        textTheme: const TextTheme(
          bodyLarge: TextStyle(color: Colors.white),
          bodyMedium: TextStyle(color: Colors.white70),
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF0D1B2A),
          elevation: 0,
        ),
      ),
      home: const MainNavigation(),
    );
  }
}

// Trip history model
class TripRecord {
  final DateTime startTime;
  final DateTime endTime;
  final double distanceKm;
  final double energyKwh;
  final double cost;
  final int segments;

  TripRecord({
    required this.startTime,
    required this.endTime,
    required this.distanceKm,
    required this.energyKwh,
    required this.cost,
    required this.segments,
  });

  Duration get duration => endTime.difference(startTime);
}

// Main navigation with bottom nav bar
class MainNavigation extends StatefulWidget {
  const MainNavigation({super.key});

  @override
  State<MainNavigation> createState() => _MainNavigationState();
}

class _MainNavigationState extends State<MainNavigation> {
  int _currentIndex = 0;
  
  // Shared state
  final List<TripRecord> tripHistory = [];
  double totalEnergyUsed = 0.0;
  double totalDistanceTraveled = 0.0;
  double totalSpent = 0.0;

  void addTrip(TripRecord trip) {
    setState(() {
      tripHistory.insert(0, trip);
      totalEnergyUsed += trip.energyKwh;
      totalDistanceTraveled += trip.distanceKm;
      totalSpent += trip.cost;
    });
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      DashboardPage(onTripComplete: addTrip),
      TripHistoryPage(trips: tripHistory),
      EnergyStatsPage(
        totalEnergy: totalEnergyUsed,
        totalDistance: totalDistanceTraveled,
        totalSpent: totalSpent,
        tripCount: tripHistory.length,
      ),
      const ChargingStationsPage(),
      const InfoPage(),
    ];

    return Scaffold(
      body: pages[_currentIndex],
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: Color(0xFF0D1B2A),
          boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 10)],
        ),
        child: BottomNavigationBar(
          currentIndex: _currentIndex,
          onTap: (i) => setState(() => _currentIndex = i),
          type: BottomNavigationBarType.fixed,
          backgroundColor: const Color(0xFF0D1B2A),
          selectedItemColor: Colors.tealAccent,
          unselectedItemColor: Colors.white54,
          items: const [
            BottomNavigationBarItem(icon: Icon(Icons.dashboard), label: 'Dashboard'),
            BottomNavigationBarItem(icon: Icon(Icons.history), label: 'History'),
            BottomNavigationBarItem(icon: Icon(Icons.bolt), label: 'Energy'),
            BottomNavigationBarItem(icon: Icon(Icons.ev_station), label: 'Stations'),
            BottomNavigationBarItem(icon: Icon(Icons.info_outline), label: 'Info'),
          ],
        ),
      ),
    );
  }
}


// Dashboard Page with enhanced UI
class DashboardPage extends StatefulWidget {
  final Function(TripRecord) onTripComplete;
  
  const DashboardPage({super.key, required this.onTripComplete});

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> with TickerProviderStateMixin {
  // Pricing settings
  double ratePerKm = 5.0; // ETB per km
  double electricityRate = 2.5; // ETB per kWh
  double efficiencyKwhPerKm = 0.15; // kWh consumed per km
  bool useTimePricing = false;
  
  // Time-based pricing multipliers
  double peakMultiplier = 1.5; // 6AM-9AM, 5PM-9PM
  double offPeakMultiplier = 0.8; // 10PM-6AM
  
  int segmentLengthMeters = 10;

  // Live data
  int totalSegments = 0;
  double distanceKm = 0.0;
  double energyKwh = 0.0;
  double totalCost = 0.0;
  bool chargingActive = false;
  DateTime? sessionStart;

  // MQTT
  final brokerController = TextEditingController(text: 'test.mosquitto.org');
  final topicController = TextEditingController(text: 'inductiveEV/segments');
  MqttServerClient? client;
  StreamSubscription<List<MqttReceivedMessage<MqttMessage>>>? sub;

  // Simulation
  bool simulationMode = true;
  Timer? simTimer;
  String lastMessage = '';

  // Animation
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    )..repeat(reverse: true);
    _pulseAnimation = Tween<double>(begin: 1.0, end: 1.15).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
    if (simulationMode) startSimulation();
  }

  @override
  void dispose() {
    _pulseController.dispose();
    stopSimulation();
    disconnectMqtt();
    super.dispose();
  }

  double _getPricingMultiplier() {
    if (!useTimePricing) return 1.0;
    final hour = DateTime.now().hour;
    if ((hour >= 6 && hour < 9) || (hour >= 17 && hour < 21)) {
      return peakMultiplier;
    } else if (hour >= 22 || hour < 6) {
      return offPeakMultiplier;
    }
    return 1.0;
  }

  void _recalculate() {
    distanceKm = (totalSegments * segmentLengthMeters) / 1000.0;
    energyKwh = distanceKm * efficiencyKwhPerKm;
    final multiplier = _getPricingMultiplier();
    final distanceCost = distanceKm * ratePerKm * multiplier;
    final energyCost = energyKwh * electricityRate * multiplier;
    totalCost = distanceCost + energyCost;
    chargingActive = totalSegments > 0;
  }

  Future<void> connectMqtt(String broker, String topic) async {
    disconnectMqtt();
    try {
      final clientId = 'flutter_${DateTime.now().millisecondsSinceEpoch}';
      client = MqttServerClient(broker, clientId);
      client!.logging(on: false);
      client!.keepAlivePeriod = 20;
      client!.onDisconnected = () => setState(() => lastMessage = 'Disconnected');

      final connMess = MqttConnectMessage().withClientIdentifier(clientId).startClean();
      client!.connectionMessage = connMess;
      
      try {
        await client!.connect();
      } catch (e) {
        setState(() => lastMessage = 'Connection error: $e');
        client?.disconnect();
        client = null;
        return;
      }

      if (client!.connectionStatus!.state == MqttConnectionState.connected) {
        setState(() => lastMessage = 'Connected to MQTT');
        client!.subscribe(topic, MqttQos.atMostOnce);
        sub = client!.updates!.listen(onMessage);
      } else {
        setState(() => lastMessage = 'Connection failed');
        client?.disconnect();
        client = null;
      }
    } catch (e) {
      setState(() => lastMessage = 'Error: $e');
      disconnectMqtt();
    }
  }

  void onMessage(List<MqttReceivedMessage<MqttMessage>> events) {
    final recMess = events[0].payload as MqttPublishMessage;
    final payload = MqttPublishPayload.bytesToStringAsString(recMess.payload.message);
    setState(() => lastMessage = 'Received: $payload');

    try {
      final parsed = json.decode(payload);
      if (parsed is Map && parsed['segments'] != null) {
        _onSegmentsUpdate((parsed['segments'] as num).toInt());
        return;
      }
    } catch (_) {}

    final seg = int.tryParse(payload.trim());
    if (seg != null) _onSegmentsUpdate(seg);
  }

  void _onSegmentsUpdate(int newSegments) {
    setState(() {
      if (sessionStart == null) sessionStart = DateTime.now();
      totalSegments += newSegments;
      _recalculate();
    });
  }

  void disconnectMqtt() {
    sub?.cancel();
    sub = null;
    client?.disconnect();
    client = null;
  }

  void startSimulation() {
    stopSimulation();
    simTimer = Timer.periodic(const Duration(seconds: 2), (_) {
      final generated = 1 + Random().nextInt(3);
      setState(() {
        if (sessionStart == null) sessionStart = DateTime.now();
        lastMessage = 'Simulated: +$generated segments';
        totalSegments += generated;
        _recalculate();
      });
    });
  }

  void stopSimulation() {
    simTimer?.cancel();
    simTimer = null;
  }

  void toggleSimulation(bool on) {
    setState(() {
      simulationMode = on;
      on ? startSimulation() : stopSimulation();
    });
  }

  void endSession() {
    if (totalSegments > 0 && sessionStart != null) {
      widget.onTripComplete(TripRecord(
        startTime: sessionStart!,
        endTime: DateTime.now(),
        distanceKm: distanceKm,
        energyKwh: energyKwh,
        cost: totalCost,
        segments: totalSegments,
      ));
    }
    resetSession();
  }

  void resetSession() {
    setState(() {
      totalSegments = 0;
      sessionStart = null;
      _recalculate();
      lastMessage = 'Session reset';
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Inductive Charging Dashboard'),
        actions: [
          IconButton(icon: const Icon(Icons.save), tooltip: 'End & Save Trip', onPressed: endSession),
          IconButton(icon: const Icon(Icons.refresh), tooltip: 'Reset', onPressed: resetSession),
          IconButton(icon: const Icon(Icons.settings), onPressed: () => _showSettings(context)),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            // Animated charging indicator
            AnimatedBuilder(
              animation: _pulseAnimation,
              builder: (context, child) {
                return Transform.scale(
                  scale: chargingActive ? _pulseAnimation.value : 1.0,
                  child: Container(
                    width: 120,
                    height: 120,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: RadialGradient(
                        colors: chargingActive
                            ? [Colors.tealAccent, Colors.teal.shade700]
                            : [Colors.grey.shade600, Colors.grey.shade800],
                      ),
                      boxShadow: chargingActive
                          ? [BoxShadow(color: Colors.tealAccent.withOpacity(0.5), blurRadius: 30, spreadRadius: 5)]
                          : [],
                    ),
                    child: Icon(
                      chargingActive ? Icons.bolt : Icons.power_off,
                      size: 60,
                      color: Colors.white,
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 8),
            Text(
              chargingActive ? 'CHARGING ACTIVE' : 'IDLE',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: chargingActive ? Colors.tealAccent : Colors.grey,
                letterSpacing: 2,
              ),
            ),
            const SizedBox(height: 24),

            // Stats grid
            Row(
              children: [
                Expanded(child: _buildStatCard('Distance', '${distanceKm.toStringAsFixed(2)} km', Icons.route)),
                const SizedBox(width: 12),
                Expanded(child: _buildStatCard('Energy', '${energyKwh.toStringAsFixed(2)} kWh', Icons.electric_bolt)),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _buildStatCard('Segments', '$totalSegments', Icons.grid_view)),
                const SizedBox(width: 12),
                Expanded(child: _buildStatCard('Total Cost', '${totalCost.toStringAsFixed(2)} ETB', Icons.payments, highlight: true)),
              ],
            ),
            const SizedBox(height: 12),

            // Pricing info
            if (useTimePricing)
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      Icon(_getPricingMultiplier() > 1 ? Icons.trending_up : Icons.trending_down,
                          color: _getPricingMultiplier() > 1 ? Colors.orange : Colors.green),
                      const SizedBox(width: 8),
                      Text(
                        'Current rate: ${(_getPricingMultiplier() * 100).toInt()}% (${_getPricingMultiplier() > 1 ? "Peak" : _getPricingMultiplier() < 1 ? "Off-Peak" : "Standard"})',
                        style: const TextStyle(color: Colors.white70),
                      ),
                    ],
                  ),
                ),
              ),

            const SizedBox(height: 16),

            // Connection controls
            _buildConnectionCard(),

            const SizedBox(height: 12),
            Text(lastMessage, style: const TextStyle(color: Colors.white54, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  Widget _buildStatCard(String label, String value, IconData icon, {bool highlight = false}) {
    return Card(
      color: highlight ? Colors.teal.shade800 : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Icon(icon, color: highlight ? Colors.tealAccent : Colors.white54, size: 28),
            const SizedBox(height: 8),
            Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: highlight ? Colors.tealAccent : Colors.white)),
            Text(label, style: const TextStyle(color: Colors.white54, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  Widget _buildConnectionCard() {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.wifi, color: Colors.white54),
                const SizedBox(width: 8),
                const Text('Connection', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                const Spacer(),
                Switch(
                  value: simulationMode,
                  onChanged: toggleSimulation,
                  activeColor: Colors.tealAccent,
                ),
                const Text('Simulation', style: TextStyle(color: Colors.white70, fontSize: 12)),
              ],
            ),
            if (!simulationMode) ...[
              const SizedBox(height: 12),
              TextField(
                controller: brokerController,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(labelText: 'MQTT Broker', labelStyle: TextStyle(color: Colors.white54)),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: topicController,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(labelText: 'Topic', labelStyle: TextStyle(color: Colors.white54)),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  ElevatedButton.icon(
                    icon: const Icon(Icons.link),
                    label: const Text('Connect'),
                    onPressed: () => connectMqtt(brokerController.text, topicController.text),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: disconnectMqtt, child: const Text('Disconnect')),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  void _showSettings(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A2A44),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModalState) => Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Pricing Settings', style: TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(height: 16),
              _settingRow('Rate per km (ETB)', ratePerKm, (v) => setModalState(() { ratePerKm = v; _recalculate(); setState(() {}); })),
              _settingRow('Electricity rate (ETB/kWh)', electricityRate, (v) => setModalState(() { electricityRate = v; _recalculate(); setState(() {}); })),
              _settingRow('Efficiency (kWh/km)', efficiencyKwhPerKm, (v) => setModalState(() { efficiencyKwhPerKm = v; _recalculate(); setState(() {}); })),
              _settingRow('Segment length (m)', segmentLengthMeters.toDouble(), (v) => setModalState(() { segmentLengthMeters = v.toInt(); _recalculate(); setState(() {}); })),
              SwitchListTile(
                title: const Text('Time-based pricing', style: TextStyle(color: Colors.white)),
                subtitle: const Text('Peak/Off-peak rates', style: TextStyle(color: Colors.white54)),
                value: useTimePricing,
                activeColor: Colors.tealAccent,
                onChanged: (v) => setModalState(() { useTimePricing = v; _recalculate(); setState(() {}); }),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _settingRow(String label, double value, Function(double) onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Expanded(child: Text(label, style: const TextStyle(color: Colors.white70))),
          SizedBox(
            width: 80,
            child: TextFormField(
              initialValue: value.toString(),
              style: const TextStyle(color: Colors.white),
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(isDense: true),
              onChanged: (v) => onChanged(double.tryParse(v) ?? value),
            ),
          ),
        ],
      ),
    );
  }
}


// Trip History Page
class TripHistoryPage extends StatelessWidget {
  final List<TripRecord> trips;

  const TripHistoryPage({super.key, required this.trips});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Trip History')),
      body: trips.isEmpty
          ? const Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.history, size: 80, color: Colors.white24),
                  SizedBox(height: 16),
                  Text('No trips recorded yet', style: TextStyle(color: Colors.white54, fontSize: 18)),
                  Text('Complete a charging session to see it here', style: TextStyle(color: Colors.white38)),
                ],
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: trips.length,
              itemBuilder: (ctx, i) => _buildTripCard(trips[i], i + 1),
            ),
    );
  }

  Widget _buildTripCard(TripRecord trip, int index) {
    final duration = trip.duration;
    final durationStr = '${duration.inMinutes}m ${duration.inSeconds % 60}s';

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Colors.teal.withOpacity(0.2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.electric_car, color: Colors.tealAccent),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Trip #$index', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                      Text(
                        '${trip.startTime.day}/${trip.startTime.month}/${trip.startTime.year} at ${trip.startTime.hour}:${trip.startTime.minute.toString().padLeft(2, '0')}',
                        style: const TextStyle(color: Colors.white54, fontSize: 12),
                      ),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('${trip.cost.toStringAsFixed(2)} ETB', style: const TextStyle(color: Colors.tealAccent, fontWeight: FontWeight.bold, fontSize: 18)),
                    Text(durationStr, style: const TextStyle(color: Colors.white54, fontSize: 12)),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                _tripStat(Icons.route, '${trip.distanceKm.toStringAsFixed(2)} km'),
                _tripStat(Icons.bolt, '${trip.energyKwh.toStringAsFixed(2)} kWh'),
                _tripStat(Icons.grid_view, '${trip.segments} seg'),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _tripStat(IconData icon, String value) {
    return Row(
      children: [
        Icon(icon, size: 16, color: Colors.white54),
        const SizedBox(width: 4),
        Text(value, style: const TextStyle(color: Colors.white70)),
      ],
    );
  }
}

// Energy Statistics Page
class EnergyStatsPage extends StatelessWidget {
  final double totalEnergy;
  final double totalDistance;
  final double totalSpent;
  final int tripCount;

  const EnergyStatsPage({
    super.key,
    required this.totalEnergy,
    required this.totalDistance,
    required this.totalSpent,
    required this.tripCount,
  });

  @override
  Widget build(BuildContext context) {
    final avgEfficiency = totalDistance > 0 ? totalEnergy / totalDistance : 0.0;
    final avgCostPerKm = totalDistance > 0 ? totalSpent / totalDistance : 0.0;
    final co2Saved = totalDistance * 0.12; // ~120g CO2 saved per km vs petrol

    return Scaffold(
      appBar: AppBar(title: const Text('Energy Statistics')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            // Summary cards
            Row(
              children: [
                Expanded(child: _summaryCard('Total Energy', '${totalEnergy.toStringAsFixed(2)} kWh', Icons.electric_bolt, Colors.amber)),
                const SizedBox(width: 12),
                Expanded(child: _summaryCard('Total Distance', '${totalDistance.toStringAsFixed(2)} km', Icons.route, Colors.blue)),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: _summaryCard('Total Spent', '${totalSpent.toStringAsFixed(2)} ETB', Icons.payments, Colors.green)),
                const SizedBox(width: 12),
                Expanded(child: _summaryCard('Total Trips', '$tripCount', Icons.repeat, Colors.purple)),
              ],
            ),
            const SizedBox(height: 24),

            // Efficiency metrics
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.analytics, color: Colors.tealAccent),
                        SizedBox(width: 8),
                        Text('Efficiency Metrics', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    const SizedBox(height: 20),
                    _metricRow('Average Efficiency', '${avgEfficiency.toStringAsFixed(3)} kWh/km'),
                    _metricRow('Average Cost per km', '${avgCostPerKm.toStringAsFixed(2)} ETB/km'),
                    _metricRow('CO₂ Emissions Saved', '${co2Saved.toStringAsFixed(1)} kg'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Environmental impact
            Card(
              color: Colors.green.shade900.withOpacity(0.5),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    const Icon(Icons.eco, color: Colors.greenAccent, size: 48),
                    const SizedBox(height: 12),
                    const Text('Environmental Impact', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 8),
                    Text(
                      'By using inductive charging, you\'ve saved approximately ${co2Saved.toStringAsFixed(1)} kg of CO₂ emissions compared to a traditional petrol vehicle.',
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white70),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _impactChip(Icons.forest, '${(co2Saved / 21).toStringAsFixed(1)} trees/year'),
                        const SizedBox(width: 12),
                        _impactChip(Icons.water_drop, '${(totalDistance * 0.05).toStringAsFixed(0)}L fuel saved'),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _summaryCard(String label, String value, IconData icon, Color color) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            Icon(icon, color: color, size: 32),
            const SizedBox(height: 8),
            Text(value, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
            Text(label, style: const TextStyle(color: Colors.white54, fontSize: 12)),
          ],
        ),
      ),
    );
  }

  Widget _metricRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: Colors.white70)),
          Text(value, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  Widget _impactChip(IconData icon, String label) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.greenAccent.withOpacity(0.2),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: Colors.greenAccent),
          const SizedBox(width: 4),
          Text(label, style: const TextStyle(color: Colors.greenAccent, fontSize: 12)),
        ],
      ),
    );
  }
}


// Charging Stations Page (Mock data for demo)
class ChargingStationsPage extends StatelessWidget {
  const ChargingStationsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final stations = [
      {'name': 'Bole Road Station', 'distance': '1.2 km', 'available': 3, 'total': 5, 'rate': 4.5},
      {'name': 'Meskel Square Hub', 'distance': '2.8 km', 'available': 1, 'total': 4, 'rate': 5.0},
      {'name': 'Airport Express Lane', 'distance': '5.5 km', 'available': 8, 'total': 10, 'rate': 4.0},
      {'name': 'Merkato Charging Zone', 'distance': '3.1 km', 'available': 0, 'total': 3, 'rate': 4.8},
      {'name': 'Piassa Downtown', 'distance': '4.2 km', 'available': 2, 'total': 6, 'rate': 5.2},
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Charging Stations'),
        actions: [
          IconButton(icon: const Icon(Icons.map), onPressed: () {}),
          IconButton(icon: const Icon(Icons.filter_list), onPressed: () {}),
        ],
      ),
      body: Column(
        children: [
          // Search bar
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: 'Search stations...',
                hintStyle: const TextStyle(color: Colors.white38),
                prefixIcon: const Icon(Icons.search, color: Colors.white54),
                filled: true,
                fillColor: const Color(0xFF1A2A44),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
          ),

          // Station list
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: stations.length,
              itemBuilder: (ctx, i) {
                final s = stations[i];
                final available = s['available'] as int;
                final total = s['total'] as int;
                final isAvailable = available > 0;

                return Card(
                  margin: const EdgeInsets.only(bottom: 12),
                  child: InkWell(
                    onTap: () => _showStationDetails(context, s),
                    borderRadius: BorderRadius.circular(16),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          Container(
                            width: 50,
                            height: 50,
                            decoration: BoxDecoration(
                              color: isAvailable ? Colors.teal.withOpacity(0.2) : Colors.red.withOpacity(0.2),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Icon(
                              Icons.ev_station,
                              color: isAvailable ? Colors.tealAccent : Colors.redAccent,
                            ),
                          ),
                          const SizedBox(width: 16),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(s['name'] as String, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    const Icon(Icons.location_on, size: 14, color: Colors.white54),
                                    const SizedBox(width: 4),
                                    Text(s['distance'] as String, style: const TextStyle(color: Colors.white54, fontSize: 12)),
                                    const SizedBox(width: 12),
                                    Icon(Icons.circle, size: 8, color: isAvailable ? Colors.green : Colors.red),
                                    const SizedBox(width: 4),
                                    Text('$available/$total available', style: TextStyle(color: isAvailable ? Colors.green : Colors.red, fontSize: 12)),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text('${s['rate']} ETB', style: const TextStyle(color: Colors.tealAccent, fontWeight: FontWeight.bold)),
                              const Text('per km', style: TextStyle(color: Colors.white38, fontSize: 10)),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _showStationDetails(BuildContext context, Map<String, dynamic> station) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1A2A44),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.ev_station, color: Colors.tealAccent, size: 32),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(station['name'] as String, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.bold)),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _detailRow(Icons.location_on, 'Distance', station['distance'] as String),
            _detailRow(Icons.power, 'Available Pads', '${station['available']}/${station['total']}'),
            _detailRow(Icons.payments, 'Rate', '${station['rate']} ETB/km'),
            _detailRow(Icons.access_time, 'Hours', '24/7'),
            _detailRow(Icons.speed, 'Power Output', '11 kW'),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                icon: const Icon(Icons.navigation),
                label: const Text('Navigate'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.teal,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                onPressed: () => Navigator.pop(ctx),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _detailRow(IconData icon, String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          Icon(icon, size: 20, color: Colors.white54),
          const SizedBox(width: 12),
          Text(label, style: const TextStyle(color: Colors.white54)),
          const Spacer(),
          Text(value, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}


// Info Page - How Inductive Charging Works
class InfoPage extends StatelessWidget {
  const InfoPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('About Inductive Charging')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Hero section
            Card(
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  gradient: LinearGradient(
                    colors: [Colors.teal.shade800, Colors.teal.shade600],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
                child: const Column(
                  children: [
                    Icon(Icons.electric_car, size: 64, color: Colors.white),
                    SizedBox(height: 16),
                    Text(
                      'Wireless EV Charging',
                      style: TextStyle(color: Colors.white, fontSize: 24, fontWeight: FontWeight.bold),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'The future of electric vehicle charging',
                      style: TextStyle(color: Colors.white70, fontSize: 14),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),

            // How it works
            _sectionTitle('How It Works'),
            _infoCard(
              Icons.waves,
              'Electromagnetic Induction',
              'Energy is transferred wirelessly using electromagnetic fields between a ground-based transmitter coil and a receiver coil on the vehicle. The system operates at around 85kHz frequency.',
            ),
            _infoCard(
              Icons.power,
              'Power Conversion',
              'AC power from the grid is converted to high-frequency AC, transmitted wirelessly, then converted back to DC to charge the vehicle\'s battery.',
            ),
            _infoCard(
              Icons.route,
              'Dynamic Charging',
              'Inductive road segments allow EVs to charge while driving. Sensors detect the vehicle and activate charging coils embedded in the road surface.',
            ),

            const SizedBox(height: 20),
            _sectionTitle('Benefits'),
            _benefitTile(Icons.cable, 'No Cables', 'Eliminates the need for physical charging cables and connectors'),
            _benefitTile(Icons.timer, 'Convenience', 'Charge while parked or even while driving on equipped roads'),
            _benefitTile(Icons.battery_charging_full, 'Smaller Batteries', 'Continuous charging allows for smaller, lighter vehicle batteries'),
            _benefitTile(Icons.eco, 'Eco-Friendly', 'Reduces emissions and supports renewable energy integration'),
            _benefitTile(Icons.security, 'Weather Resistant', 'Works in rain, snow, and extreme temperatures'),

            const SizedBox(height: 20),
            _sectionTitle('Efficiency & Costs'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    _efficiencyRow('Transfer Efficiency', '90-95%'),
                    _efficiencyRow('Power Output', '3.3 - 22 kW'),
                    _efficiencyRow('Air Gap Tolerance', '10-25 cm'),
                    _efficiencyRow('Alignment Tolerance', '±10 cm'),
                    const Divider(color: Colors.white24),
                    const SizedBox(height: 8),
                    const Text(
                      'Cost calculation includes distance traveled, energy consumed, and time-based pricing factors.',
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 20),
            _sectionTitle('This App'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const [
                    Text(
                      'University Prototype Dashboard',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                    SizedBox(height: 12),
                    Text(
                      'This app demonstrates an inductive road charging system:\n\n'
                      '• Receives segment counts from ESP8266/Arduino via MQTT\n'
                      '• Calculates distance based on segment length\n'
                      '• Computes charging costs with configurable rates\n'
                      '• Supports time-based pricing (peak/off-peak)\n'
                      '• Tracks energy consumption and CO₂ savings\n'
                      '• Maintains trip history for analysis\n\n'
                      'Simulation mode allows testing without hardware.',
                      style: TextStyle(color: Colors.white70, height: 1.5),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(height: 20),
            _sectionTitle('Technical Specs'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    _specRow('Protocol', 'MQTT over WebSocket'),
                    _specRow('Default Broker', 'test.mosquitto.org'),
                    _specRow('Topic Format', 'inductiveEV/segments'),
                    _specRow('Payload', 'JSON or plain integer'),
                    _specRow('Currency', 'ETB (Ethiopian Birr)'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(String title) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Text(
        title,
        style: const TextStyle(color: Colors.tealAccent, fontSize: 18, fontWeight: FontWeight.bold),
      ),
    );
  }

  Widget _infoCard(IconData icon, String title, String description) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Colors.teal.withOpacity(0.2),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: Colors.tealAccent),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                  const SizedBox(height: 6),
                  Text(description, style: const TextStyle(color: Colors.white70, height: 1.4)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _benefitTile(IconData icon, String title, String subtitle) {
    return ListTile(
      leading: Icon(icon, color: Colors.tealAccent),
      title: Text(title, style: const TextStyle(color: Colors.white)),
      subtitle: Text(subtitle, style: const TextStyle(color: Colors.white54, fontSize: 12)),
      contentPadding: EdgeInsets.zero,
    );
  }

  Widget _efficiencyRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: Colors.white70)),
          Text(value, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  Widget _specRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: const TextStyle(color: Colors.white54)),
          Text(value, style: const TextStyle(color: Colors.tealAccent)),
        ],
      ),
    );
  }
}
