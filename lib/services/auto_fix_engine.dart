/// Background Auto Fix engine.
///
/// Runs the safe, small fixes (empty boxes, margin, font minimum,
/// text fit) automatically whenever a project is loaded or saved, so
/// little errors are corrected in the background without the user
/// having to open Preflight. It never deletes, shortens or rewrites
/// news text, and it is idempotent: running it on an already-fixed
/// project changes nothing.
library;

import '../models/project.dart';
import 'designer_tools_service.dart';

abstract final class AutoFixEngine {
  /// Fixes [project] in place; returns what changed.
  static AutoFixResult run(NewspaperProject project) => autoFixProject(project);
}
