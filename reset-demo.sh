#!/bin/bash

# reset-demo.sh
# This script finds newly created custom fields on the Account object,
# deletes them, and deploys the current project state
#
# Usage: ./reset-demo.sh [--dry-run] [--force]
#   --dry-run: Show what would be deleted without actually deleting
#   --force: Skip confirmation prompt

set -e  # Exit on any error

# Parse command line arguments
DRY_RUN=false
FORCE=false

while [[ $# -gt 0 ]]; do
    case $1 in
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        --force)
            FORCE=true
            shift
            ;;
        -h|--help)
            echo "Usage: $0 [--dry-run] [--force]"
            echo "  --dry-run: Show what would be deleted without actually deleting"
            echo "  --force: Skip confirmation prompt"
            exit 0
            ;;
        *)
            print_error "Unknown option: $1"
            echo "Use --help for usage information"
            exit 1
            ;;
    esac
done

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

# Function to print colored output
print_status() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

print_success() {
    echo -e "${GREEN}[SUCCESS]${NC} $1"
}

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Check if required tools are installed
if ! command -v sf &> /dev/null; then
    print_error "Salesforce CLI (sf) is not installed. Please install it first."
    exit 1
fi

if ! command -v jq &> /dev/null; then
    print_error "jq is not installed. Please install it first (brew install jq on macOS)."
    exit 1
fi

# Check if we're authenticated
if ! sf org display &> /dev/null; then
    print_error "Not authenticated to any Salesforce org. Please run 'sf org login web' first."
    exit 1
fi

print_status "Starting demo reset process..."

# Get current org info
ORG_INFO=$(sf org display --json)
ORG_ALIAS=$(echo $ORG_INFO | jq -r '.result.alias // .result.username')
print_status "Connected to org: $ORG_ALIAS"

# Create temporary directory for field metadata
TEMP_DIR=$(mktemp -d)
trap "rm -rf $TEMP_DIR" EXIT

print_status "Step 1: Retrieving current custom fields from org..."

# Query all custom fields on Account object from the org (only __c fields, not __pc)
print_status "Querying custom fields from org..."
sf data query --query "SELECT QualifiedApiName, DeveloperName FROM FieldDefinition WHERE EntityDefinition.QualifiedApiName = 'Account' AND QualifiedApiName LIKE '%__c' AND (NOT QualifiedApiName LIKE '%__pc')" --json > "$TEMP_DIR/org_fields.json"

if [ $? -ne 0 ]; then
    print_error "Failed to query fields from org"
    print_status "Trying alternative query method..."
    # Alternative query using SOQL
    sf data query --query "SELECT QualifiedApiName FROM FieldDefinition WHERE EntityDefinition.QualifiedApiName = 'Account' AND QualifiedApiName LIKE '%__c' AND (NOT QualifiedApiName LIKE '%__pc')" --json > "$TEMP_DIR/org_fields.json"
    
    if [ $? -ne 0 ]; then
        print_error "Failed to query fields using alternative method"
        exit 1
    fi
fi

# Extract field names from org query
jq -r '.result.records[].QualifiedApiName' "$TEMP_DIR/org_fields.json" | sort > "$TEMP_DIR/org_fields.txt"

print_status "Found $(wc -l < "$TEMP_DIR/org_fields.txt") custom fields in org"

# Get field names from project
print_status "Step 2: Analyzing project field definitions..."

PROJECT_FIELDS_DIR="force-app/main/default/objects/Account/fields"
if [ ! -d "$PROJECT_FIELDS_DIR" ]; then
    print_error "Project fields directory not found: $PROJECT_FIELDS_DIR"
    exit 1
fi

# Extract field names from project metadata files
find "$PROJECT_FIELDS_DIR" -name "*.field-meta.xml" -exec basename {} .field-meta.xml \; | sort > "$TEMP_DIR/project_fields.txt"

print_status "Found $(wc -l < "$TEMP_DIR/project_fields.txt") field definitions in project"

# Find fields that exist in org but not in project (newly created fields)
print_status "Step 3: Identifying newly created fields..."

comm -23 "$TEMP_DIR/org_fields.txt" "$TEMP_DIR/project_fields.txt" > "$TEMP_DIR/new_fields.txt"

NEW_FIELD_COUNT=$(wc -l < "$TEMP_DIR/new_fields.txt")
if [ $NEW_FIELD_COUNT -eq 0 ]; then
    print_success "No newly created fields found. Org is already in sync with project."
    print_status "Step 4: Deploying current project state..."
    
    # Deploy the current project (no fields to delete)
    sf project deploy start --source-dir force-app --wait 10
    
    if [ $? -eq 0 ]; then
        print_success "Successfully deployed project to org"
    else
        print_error "Failed to deploy project. Check the deployment status."
        exit 1
    fi
else
    print_warning "Found $NEW_FIELD_COUNT newly created fields:"
    cat "$TEMP_DIR/new_fields.txt" | while read field; do
        echo "  - $field"
    done
    
    if [ "$DRY_RUN" = true ]; then
        print_status "DRY RUN: Would delete the above fields"
        print_status "DRY RUN: Would deploy current project state"
        print_success "Dry run completed. Use without --dry-run to perform actual changes."
        exit 0
    fi
    
    # Confirm deletion unless --force is used
    if [ "$FORCE" = false ]; then
        echo
        read -p "Do you want to delete these fields? (y/N): " -n 1 -r
        echo
        if [[ ! $REPLY =~ ^[Yy]$ ]]; then
            print_status "Field deletion cancelled by user."
            exit 0
        fi
    else
        print_status "Force mode enabled - proceeding with deletion without confirmation"
    fi
    
    print_status "Step 4: Creating destructive changes for field deletion..."
    
    # Create destructive changes package for field deletion
    mkdir -p "$TEMP_DIR/destructiveChanges"
    
    # Create destructive changes for each field
    cat > "$TEMP_DIR/destructiveChanges/destructiveChanges.xml" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<Package xmlns="http://soap.sforce.com/2006/04/metadata">
    <types>
EOF
    
    # Add each field to destructive changes
    cat "$TEMP_DIR/new_fields.txt" | while read field; do
        echo "        <members>Account.$field</members>" >> "$TEMP_DIR/destructiveChanges/destructiveChanges.xml"
    done
    
    cat >> "$TEMP_DIR/destructiveChanges/destructiveChanges.xml" << EOF
        <name>CustomField</name>
    </types>
    <version>64.0</version>
</Package>
EOF
    
    print_status "Step 4: Deploying project with field deletions..."
    
    # Deploy project with destructive changes in a single command
    sf project deploy start --manifest temp-deploy-manifest.xml --post-destructive-changes "$TEMP_DIR/destructiveChanges/destructiveChanges.xml" --wait 10
    
    if [ $? -eq 0 ]; then
        print_success "Successfully deleted $NEW_FIELD_COUNT fields and deployed project"
    else
        print_error "Failed to delete fields or deploy project. Check the deployment status."
        exit 1
    fi
fi

print_success "Demo reset completed successfully!"
print_status "Org is now synchronized with the project state."

# Cleanup
rm -rf "$TEMP_DIR"
