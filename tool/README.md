# Project tool

Checks, creates and edits paths and autos of a robot project from the command line.

    PP_PROJECT="C:/path/to/robot/project" PP_COMMAND='{"tool":"check_project"}' flutter test tool/project_tool.dart

| tool | input |
|---|---|
| `list_project` | none |
| `read_item` | `kind` (`path` or `auto`), `name` |
| `check_project` | none |
| `create_path` | `name`, `waypoints` `[{x, y, heading?}]`, `start_rotation?`, `end_rotation?`, `folder?` |
| `create_auto` | `name`, `steps` `[{type: path / command / wait, name?, seconds?}]`, `folder?` |

Put `input` next to `tool`: `{"tool":"read_item","input":{"kind":"auto","name":"X"}}`.
`edit_path` and `edit_auto` change an existing item right away, without asking (inputs: `lib/services/ai/ai_tools.dart`). Nothing is ever deleted. Reopen the project in the app to see new ones.
