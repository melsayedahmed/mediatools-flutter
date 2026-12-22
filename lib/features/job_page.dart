import 'package:material_ui/material_ui.dart';

import '../data/jobs.dart';
import '../widgets/job_view.dart';
import '../widgets/ui.dart';

/// A task that was left to run, opened again from the bar.
class JobPage extends StatefulWidget {
  const JobPage(this.job, {super.key});
  final Job job;

  @override
  State<JobPage> createState() => _JobPageState();
}

class _JobPageState extends State<JobPage> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.job.seen = true);
    widget.job.addListener(_changed);
  }

  void _changed() {
    if (widget.job.phase == Phase.cancelled && widget.job.files.isEmpty && mounted) Navigator.maybePop(context);
  }

  @override
  void dispose() {
    widget.job.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
        onPopInvokedWithResult: (popped, _) {
          if (popped && widget.job.running) widget.job.seen = false;
        },
        child: Scaffold(appBar: AppBar(title: Text(widget.job.title)), body: PageBody(children: [JobView(widget.job)])),
      );
}
