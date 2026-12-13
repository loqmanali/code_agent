// spec: CA-4, CA-6
import 'package:dart_mcp/server.dart';

import '../model/query.dart';

const queryKinds = {
  'class': QueryKind.klass,
  'widget': QueryKind.widget,
  'provider': QueryKind.provider,
  'file': QueryKind.file,
};

/// A tool that takes [properties] and `root`, nothing else: a misspelt
/// argument must not be dropped and answered as if it was never sent.
Tool _tool(
  String name,
  String description,
  Map<String, Schema> properties, {
  List<String>? required,
}) => Tool(
  name: name,
  description: description,
  annotations: ToolAnnotations(readOnlyHint: true, openWorldHint: false),
  inputSchema: ObjectSchema(
    properties: {
      ...properties,
      'root': Schema.string(
        description: 'Project folder. Default: the working directory.',
      ),
    },
    required: required,
    additionalProperties: false,
  ),
);

final mapTool = _tool(
  'map',
  'The shape of a Flutter project: features, layers, screens, providers, '
      'routes, long and broken files.',
  {},
);

final queryTool = _tool(
  'query',
  'Finds classes, widgets, providers and files whose name holds `text`. '
      'Exact names come first. With `usages`, also every place that refers to '
      'them (needs `pub get`; the first such call on a project takes some '
      'seconds).',
  {
    'text': Schema.string(description: 'Part of a name, any case.'),
    'kind': UntitledSingleSelectEnumSchema(values: [...queryKinds.keys]),
    'usages': Schema.bool(),
    'from': IntegerSchema(minimum: 0, description: 'The line to page from.'),
  },
  required: ['text'],
);

final checkTool = _tool(
  'check',
  'Rule violations, as the project\'s own scanners report them. '
      '`scope`, `paths` and `rules` only filter; `from` pages.',
  {
    'scope': UntitledSingleSelectEnumSchema(
      values: ['all', 'changed', 'paths'],
    ),
    'paths': ListSchema(
      items: Schema.string(),
      description: 'Files or folders, with scope `paths`.',
    ),
    'rules': ListSchema(items: Schema.string()),
    'from': IntegerSchema(minimum: 0),
  },
);
