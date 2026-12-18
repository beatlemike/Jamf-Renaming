#!/bin/zsh --no-rcs

####################################################################################################
#
# Rename via Asset Tag
#
####################################################################################################
#
# Description
#
#   Renames the local Mac computer (ComputerName / LocalHostName / HostName) to "S<assetTag>" or
#   "A<assetTag>" based on the orgAvpDean EA and Asset Tag values stored in the Jamf Pro
#   computer inventory record, then pushes the new name back to Jamf and triggers a recon so the
#   record stays in sync.
#
####################################################################################################
#
# HISTORY
#
#   Version 1.0.0, 12.17.2026, Mike Fredette (@beatlemike)
#
####################################################################################################

####################################################################################################
#
# Global Variables
#
####################################################################################################

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Jamf Parameters
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

jamf_url="$4"                           # Jamf Pro base URL (eg: https://yourorg.jamfcloud.com)
api_user="$5"                           # API username
api_pass="$6"                           # API password
force_run="${7:-"false"}"               # Set "true" to rename even if the name is already correct

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Variable Types
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

jamf_binary="/usr/local/bin/jamf"                       # Jamf binary path
org_ea_name="orgAvpDean"                             # EA holding the org / AVP / Dean
asi_org_value="Assoc. Students Inc."                    # Org value that gets the "A" prefix

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# User
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Get the logged in user and their home folder
logged_in_user=$(/usr/bin/stat -f %Su /dev/console)
user_home=$(/usr/bin/dscl . -read "/Users/$logged_in_user" NFSHomeDirectory | /usr/bin/awk '{print $2}')

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Logging
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Use the user's Logs folder if someone's logged in, otherwise the system Logs folder
if [[ -z "$logged_in_user" || "$logged_in_user" == "root" || "$logged_in_user" == "loginwindow" ]]; then
	log_dir="/Library/Logs/ORG"
else
	log_dir="$user_home/Library/Logs/ORG"
fi
log_name="Rename via Asset Tag $(/bin/date "+%Y-%m-%d %H.%M.%S").log"
logfile="$log_dir/$log_name"

####################################################################################################
#
# Functions
#
####################################################################################################

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Logging
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Logs a timestamped message to terminal
logMe() {
	local msg="$1"
	local notimestamp="$2"

	if [[ -z "$msg" || -n "$notimestamp" ]]; then
		echo "$msg"
		[[ -n "$logfile" ]] && echo "$msg" >> "$logfile"
		return
	fi

	local ts
	ts=$(date "+%b %e %T")

	echo "$ts $msg"
	[[ -n "$logfile" ]] && echo "$ts $msg" >> "$logfile"
}

# Logs a success message
logSuccess() {
	logMe "✅ $1"
}

# Logs a warning message
logWarn() {
	logMe "⚠️ $1"
}

# Logs an error message
logError() {
	logMe "❌ $1"
}

# Logs the closing banner and exits with the given code
exitScript() {
	logMe ""
	logMe "================================================================" "banner"
	if [[ "$1" -eq 0 ]]; then
		logMe " ✅ Rename via Asset Tag Complete" "banner"
	else
		logMe " ❌ Rename via Asset Tag Failed ($1)" "banner"
	fi
	logMe "================================================================" "banner"

	exit "$1"
}

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# API Token
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Trades the API user/pass for a short-lived bearer token
getBearerToken() {
	/usr/bin/curl -s -u "$api_user:$api_pass" \
		-X POST "$jamf_url/api/v1/auth/token" | \
		/usr/bin/jq -r '.token // empty'
}

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# API
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Pulls this Mac computer's hardware serial number locally
getSerialNumber() {
	/usr/sbin/ioreg -c IOPlatformExpertDevice -d 2 | /usr/bin/awk -F'"' '/IOPlatformSerialNumber/{print $4}'
}

# Looks up the Jamf computer ID by serial number ($1 = serial, $2 = token)
getComputerID() {
	/usr/bin/curl -s -G \
		-H "Authorization: Bearer $2" \
		--data-urlencode 'filter=hardware.serialNumber=="'"$1"'"' \
		--data-urlencode 'section=GENERAL' \
		"$jamf_url/api/v1/computers-inventory" | \
		/usr/bin/jq -r '.results[0].id // empty'
}

# Pulls the sections holding the asset tag and EAs ($1 = computer ID, $2 = token)
getInventoryDetail() {
	/usr/bin/curl -s \
		-H "Authorization: Bearer $2" \
		"$jamf_url/api/v4/computers-inventory-detail/$1?sections=GENERAL,EXTENSION_ATTRIBUTES,USER_AND_LOCATION"
}

# Pulls general.assetTag out of the inventory detail ($1 = JSON)
getAssetTagValue() {
	printf '%s' "$1" | /usr/bin/jq -r '.general.assetTag // empty'
}

# Pulls a named EA's first value, checking every level it can live at ($1 = JSON, $2 = EA name)
getExtensionAttributeValue() {
	printf '%s' "$1" | /usr/bin/jq -r --arg ea_name "$2" \
		'(.extensionAttributes[]?, .general.extensionAttributes[]?, .userAndLocation.extensionAttributes[]?)
		| select(.name == $ea_name) | .values[0] // empty' | \
		/usr/bin/head -n 1
}

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Naming
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Applies the new name to all three local naming fields
setComputerNames() {
	logMe "Setting system names to '$1'..."
	/usr/sbin/scutil --set ComputerName "$1"
	/usr/sbin/scutil --set LocalHostName "$1"
	/usr/sbin/scutil --set HostName "$1"
}

# Pushes the new name to Jamf and runs recon so inventory catches up
updateJamfRecord() {
	local recon_output
	local recon_status

	logMe "Updating Jamf record..."
	"$jamf_binary" setComputerName -name "$1" >/dev/null 2>&1

	logMe "Running recon..."
	recon_output=$("$jamf_binary" recon 2>&1)
	recon_status=$?

	if [[ $recon_status -eq 0 ]]; then
		logSuccess "Inventory completed"
	else
		logWarn "Inventory error (exit code $recon_status), next inventory will retry"
		printf '%s\n' "$recon_output" | /usr/bin/grep -i "error" | while IFS= read -r error_line; do
			logWarn "Recon error: $error_line"
		done
	fi
}

####################################################################################################
#
# Do The Thing
#
####################################################################################################

/bin/mkdir -p "$log_dir"
[[ "$log_dir" == "$user_home"* ]] && /usr/sbin/chown -R "$logged_in_user" "$log_dir"
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Begin Log
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "================================================================" "banner"
logMe " Rename via Asset Tag" "banner"
logMe "================================================================" "banner"
logMe ""

logSuccess "Logged in user: $logged_in_user"
logSuccess "User home: $user_home"
logMe ""

# Bail early if the policy is missing the URL or API creds
if [[ -z "$jamf_url" || -z "$api_user" || -z "$api_pass" ]]; then
	logError "Missing Jamf URL or API credentials (parameters 4-6)"
	exitScript 1
fi

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Jamf Lookup
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "----------------------------------------------------------------" "banner"
logMe " Jamf Lookup" "banner"
logMe "----------------------------------------------------------------" "banner"
logMe ""

# Authenticate and grab a bearer token
token=$(getBearerToken)
if [[ -z "$token" ]]; then
	logError "Failed to get a bearer token, check the API username/password"
	exitScript 1
fi
logSuccess "Bearer token received"

# Look up the computer ID by serial number
serial_number=$(getSerialNumber)
logMe "Serial number: $serial_number"
computer_id=$(getComputerID "$serial_number" "$token")
if [[ -z "$computer_id" ]]; then
	logError "No Jamf computer record found for serial $serial_number"
	exitScript 1
fi
logSuccess "Computer ID: $computer_id"

# Pull inventory detail in one call, then parse out the asset tag and org EA
inventory_detail=$(getInventoryDetail "$computer_id" "$token")
asset_tag=$(getAssetTagValue "$inventory_detail")
org_value=$(getExtensionAttributeValue "$inventory_detail" "$org_ea_name")
logMe "Raw asset tag: '$asset_tag'"
logMe "$org_ea_name: '$org_value'"

# No asset tag, no new name
if [[ -z "$asset_tag" ]]; then
	logWarn "Asset tag empty, nothing to rename"
	exitScript 0
fi
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Rename
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "----------------------------------------------------------------" "banner"
logMe " Rename" "banner"
logMe "----------------------------------------------------------------" "banner"
logMe ""

# Strip anything that isn't alphanumeric or a hyphen
clean_tag=$(printf '%s' "$asset_tag" | /usr/bin/tr -cd '[:alnum:]-')

# Assoc. Students Inc. Mac computers get an "A" prefix instead of the standard "S"
if [[ "$org_value" == "$asi_org_value" ]]; then
	name_prefix="A"
else
	name_prefix="S"
fi
new_name="$name_prefix$clean_tag"

# Log the expected name change
current_name=$(/usr/sbin/scutil --get ComputerName 2>/dev/null)
logMe "Current name: '$current_name'"
logMe "New name: '$new_name'"

# Skip the rename if the name is already correct, unless force_run is set for testing
if [[ "$current_name" == "$new_name" && "$force_run" != "true" ]]; then
	logSuccess "Name already correct"
	exitScript 0
elif [[ "$current_name" == "$new_name" ]]; then
	logWarn "Name already correct, but forceRun is set - continuing anyway"
fi

# Change the name locally and in Jamf
setComputerNames "$new_name"
updateJamfRecord "$new_name"

####################################################################################################
#
# Exit
#
####################################################################################################

exitScript 0
