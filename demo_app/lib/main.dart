import 'package:material_ui/material_ui.dart';

void main() => runApp(const DemoApp());

class DemoApp extends StatelessWidget {
  const DemoApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Demo',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(colorSchemeSeed: const Color(0xFF1565C0)),
      home: const TasksScreen(),
    );
  }
}

class TasksScreen extends StatefulWidget {
  const TasksScreen({super.key});

  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

class _TasksScreenState extends State<TasksScreen> {
  final _tasks = {
    'Tap me to tick me off': false,
    'Scroll, type and swipe 👋': false,
    'કેમ છો? नमस्ते': false,
  };
  final _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _add() {
    final text = _input.text.trim();
    if (text.isEmpty) return;
    setState(() => _tasks[text] = false);
    _input.clear();
  }

  @override
  Widget build(BuildContext context) {
    final done = _tasks.values.where((v) => v).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Live demo')),
      body: ListView(
        children: [
          ListTile(title: Text('$done of ${_tasks.length} done')),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: LinearProgressIndicator(value: done / _tasks.length),
          ),
          for (final task in _tasks.keys)
            CheckboxListTile(
              title: Text(task),
              value: _tasks[task],
              onChanged: (v) => setState(() => _tasks[task] = v!),
            ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: _input,
              onSubmitted: (_) => _add(),
              decoration: InputDecoration(
                labelText: 'Add a task',
                border: const OutlineInputBorder(),
                suffixIcon: IconButton(
                  tooltip: 'Add',
                  onPressed: _add,
                  icon: const Icon(Icons.add),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
