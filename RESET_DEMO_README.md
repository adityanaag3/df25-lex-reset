# Reset Demo Script

The `reset-demo.sh` script helps you reset your Salesforce org to match the current project state by removing any custom fields that were created directly in the org but are not present in your project metadata.

## What it does

1. **Identifies newly created fields**: Compares custom fields in your org with those defined in your project
2. **Deletes extra fields**: Removes any custom fields that exist in the org but not in the project
3. **Deploys project state**: Ensures your org matches the current project metadata

## Prerequisites

- Salesforce CLI (`sf`) installed and authenticated
- `jq` command-line JSON processor installed
- Access to a Salesforce org

## Usage

```bash
# Basic usage (with confirmation prompt)
./reset-demo.sh

# Dry run - see what would be deleted without making changes
./reset-demo.sh --dry-run

# Force mode - skip confirmation prompt
./reset-demo.sh --force

# Show help
./reset-demo.sh --help
```

## Examples

```bash
# See what fields would be deleted
./reset-demo.sh --dry-run

# Reset the org without confirmation prompts
./reset-demo.sh --force

# Interactive reset (default)
./reset-demo.sh
```

## Safety Features

- **Dry run mode**: Preview changes before executing
- **Confirmation prompt**: Asks for confirmation before deleting fields
- **Field validation**: Only targets custom fields (ending with `__c`)
- **Error handling**: Stops execution on any errors
- **Temporary files**: Uses secure temporary directories that are cleaned up

## Troubleshooting

- **"Not authenticated"**: Run `sf org login web` first
- **"jq not found"**: Install jq with `brew install jq` (macOS) or your package manager
- **Deployment fails**: Check your org's deployment settings and field dependencies

## Notes

- The script only affects custom fields on the Account object
- Standard Salesforce fields are never modified
- The script creates temporary destructive change packages for field deletion
- All temporary files are automatically cleaned up
