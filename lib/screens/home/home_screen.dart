import 'package:flutter/material.dart';
import '../../../app_routes.dart';
import '../scan/camera_screen.dart';


class HomeScreen extends StatefulWidget {
  final VoidCallback onViewHistory;

  const HomeScreen({
    super.key,
    required this.onViewHistory,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animationController;
  late final Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();

    _animationController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);

    _pulseAnimation = Tween<double>(
      begin: 0.99,
      end: 1.02,
    ).animate(
      CurvedAnimation(
        parent: _animationController,
        curve: Curves.easeInOut,
      ),
    );
  }

  @override
  void dispose() {
    _animationController.dispose();
    super.dispose();
  }

  Future<void> _openCamera() async {
    // Not pushNamed<CapturedCard>: routes from the routes table are
    // Route<dynamic>, so a typed push throws. Check the result type instead.
    final result = await Navigator.pushNamed(context, AppRoutes.camera);
    if (result is! CapturedCard || !mounted) return;

    // TODO(camera-upload story): send result.bytes to /api/identify and show
    // the Result screen instead of this confirmation.
    final sizeKb = (result.bytes.lengthInBytes / 1024).round();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Card captured ($sizeKb KB).')),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF10182F),
      appBar: AppBar(
        automaticallyImplyLeading: false,
        backgroundColor: const Color(0xFF1D2C5E),
        foregroundColor: Colors.white,
        title: const Text('Pokemon Card Scanner'),
        actions: [
          IconButton(
            tooltip: 'Profile and login',
            icon: const Icon(Icons.account_circle_outlined),
            onPressed: () {
              Navigator.pushNamed(context, AppRoutes.login);
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            'Welcome back!',
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
          ),
          const SizedBox(height: 8),
          Text(
            'Scan and organize your cards in one place.',
            style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      color: const Color(0xFFD9E1FF),
                    ),
          ),
          const SizedBox(height: 24),

          // Main hero section
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [
                  Color(0xFFE3350D),
                  Color(0xFFFFCB05),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Builder(
                  builder: (context) {
                    final reduceMotion = MediaQuery.of(context).disableAnimations;

                    return ScaleTransition(
                      scale: reduceMotion
                          ? const AlwaysStoppedAnimation<double>(1.0)
                          : _pulseAnimation,
                      child: const Icon(
                        Icons.document_scanner_outlined,
                        color: Colors.white,
                        size: 44,
                        semanticLabel: 'Document scanner',
                      ),
                    );
                  },
                ),
                const SizedBox(height: 16),
                const Text(
                  'Ready to scan?',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 26,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Scan multiple cards during one session and review the results afterward.',
                  style: TextStyle(
                    color: Colors.white70,
                    fontSize: 15,
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: const Color(0xFFFFCB05),
                    foregroundColor: const Color(0xFF1D2C5E),
                  ),
                  onPressed: _openCamera,
                  icon: const Icon(Icons.camera_alt),
                  label: const Text('Start Scanning'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 28),

          Text(
            'Your Activity',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
          ),
          const SizedBox(height: 12),

          Row(
            children: const [
              _StatCard(
                value: '8',
                label: 'Cards Scanned',
                icon: Icons.style,
              ),
              SizedBox(width: 12),
              _StatCard(
                value: '3',
                label: 'Sessions',
                icon: Icons.history,
              ),
            ],
          ),
          const SizedBox(height: 28),

          Text(
            'Recent Scans',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
          ),
          const SizedBox(height: 12),
          Card(
            color: const Color(0xFF1D2C5E),
            child: ListTile(
              leading: const CircleAvatar(
                backgroundColor: Color(0xFFE3350D),
                foregroundColor: Colors.white,
                child: Icon(Icons.style),
              ),
              title: const Text(
                'Latest scan session',
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
              subtitle: const Text(
                '3 cards scanned today',
                style: TextStyle(
                  color: Color(0xFFD9E1FF),
                ),
              ),
              trailing: const Icon(
                Icons.chevron_right,
                color: Colors.white,
              ),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFFFFCB05),
              side: const BorderSide(color: Color(0xFFFFCB05)),
            ),
            onPressed: widget.onViewHistory,
            icon: const Icon(Icons.history),
            label: const Text('View Scan History'),
          ),
          const SizedBox(height: 28),

          Text(
            'How It Works',
            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
          ),
          const SizedBox(height: 12),
          const _StepTile(
            number: '1',
            title: 'Scan',
            description: 'Point your camera at a card.',
          ),
          const _StepTile(
            number: '2',
            title: 'Review',
            description: 'Check the detected card information.',
          ),
          const _StepTile(
            number: '3',
            title: 'Save',
            description: 'Keep your scanned cards in history.',
          ),
        ],
      ),
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.value,
    required this.label,
    required this.icon,
  });

  final String value;
  final String label;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Card(
        color: const Color(0xFF1D2C5E),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: const Color(0xFFFFCB05)),
              const SizedBox(height: 12),
              Text(
                value,
                style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                    ),
              ),
              Text(
                label,
                style: const TextStyle(
                  color: Color(0xFFD9E1FF),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StepTile extends StatelessWidget {
  const _StepTile({
    required this.number,
    required this.title,
    required this.description,
  });

  final String number;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: const Color(0xFFFFCB05),
        foregroundColor: const Color(0xFF1D2C5E),
        child: Text(number),
      ),
      title: Text(
        title,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.bold,
        ),
      ),
      subtitle: Text(
        description,
        style: const TextStyle(
          color: Color(0xFFD9E1FF),
        ),
      ),
    );
  }
}