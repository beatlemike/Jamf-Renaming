#!/bin/zsh --no-rcs

####################################################################################################
#
# Rename via AD
#
####################################################################################################
#
# Description
#
#   Renames the local Mac computer (ComputerName / LocalHostName / HostName) to the Active
#   Directory Computer Account EA found in the Jamf Pro computer inventory record, then pushes the
#   new name back to Jamf and triggers a recon so the record stays in sync.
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
client_id="$5"                          # API client ID
client_secret="$6"                      # API client secret
force_run="${7:-"false"}"               # Set "true" to rename even if the name is already correct

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Variable Types
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

jamf_binary="/usr/local/bin/jamf"                       # Jamf binary path
ad_ea_name="Active Directory Computer Account"          # EA holding the AD computer name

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
log_name="Rename via AD $(/bin/date "+%Y-%m-%d %H.%M.%S").log"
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
		logMe " ✅ Rename via AD Complete" "banner"
	else
		logMe " ❌ Rename via AD Failed ($1)" "banner"
	fi
	logMe "================================================================" "banner"

	exit "$1"
}

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# API Token
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

# Trades the client ID/secret for a short-lived bearer token
getBearerToken() {
	/usr/bin/curl -s -X POST "$jamf_url/api/oauth/token" \
		-H "Content-Type: application/x-www-form-urlencoded" \
		-H "accept: application/json" \
		--data-urlencode "grant_type=client_credentials" \
		--data-urlencode "client_id=$client_id" \
		--data-urlencode "client_secret=$client_secret" | \
		/usr/bin/jq -r '.access_token // empty'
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

# Pulls the USER_AND_LOCATION section for the AD EA ($1 = computer ID, $2 = token)
getInventoryDetail() {
	/usr/bin/curl -s \
		-H "Authorization: Bearer $2" \
		"$jamf_url/api/v4/computers-inventory-detail/$1?sections=USER_AND_LOCATION"
}

# Pulls a named EA's first value out of the inventory detail ($1 = JSON, $2 = EA name)
getExtensionAttributeValue() {
	printf '%s' "$1" | /usr/bin/jq -r --arg ea_name "$2" \
		'.userAndLocation.extensionAttributes[]? | select(.name == $ea_name) | .values[0] // empty'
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
logMe " Rename via AD" "banner"
logMe "================================================================" "banner"
logMe ""

logSuccess "Logged in user: $logged_in_user"
logSuccess "User home: $user_home"
logMe ""

# Bail early if the policy is missing the URL or API creds
if [[ -z "$jamf_url" || -z "$client_id" || -z "$client_secret" ]]; then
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

# Grab the serial number and current name
serial_number=$(getSerialNumber)
current_name=$(/usr/sbin/scutil --get ComputerName 2>/dev/null)
logMe "Serial number: $serial_number"
logMe "Current name: $current_name"

# Authenticate and grab a bearer token
token=$(getBearerToken)
if [[ -z "$token" ]]; then
	logError "Failed to get a bearer token, check the client ID/secret"
	exitScript 1
fi
logSuccess "Bearer token received"

# Look up the computer ID by serial number
computer_id=$(getComputerID "$serial_number" "$token")
if [[ -z "$computer_id" ]]; then
	logError "No Jamf computer record found for serial $serial_number"
	exitScript 1
fi
logSuccess "Computer ID: $computer_id"

# Pull USER_AND_LOCATION and parse out the AD computer account EA
inventory_detail=$(getInventoryDetail "$computer_id" "$token")
ad_computer_name=$(getExtensionAttributeValue "$inventory_detail" "$ad_ea_name")
if [[ -z "$ad_computer_name" ]]; then
	logWarn "No Active Directory computer account found, nothing to rename"
	exitScript 0
fi
logSuccess "AD computer account: $ad_computer_name"
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Rename
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "----------------------------------------------------------------" "banner"
logMe " Rename" "banner"
logMe "----------------------------------------------------------------" "banner"
logMe ""

# Uppercase both names so the compare isn't case sensitive
upper_current_name=$(printf '%s' "$current_name" | /usr/bin/tr '[:lower:]' '[:upper:]')
upper_ad_name=$(printf '%s' "$ad_computer_name" | /usr/bin/tr '[:lower:]' '[:upper:]')

# Skip the rename if the name is already correct, unless force_run is set for testing
if [[ "$upper_current_name" == "$upper_ad_name" && "$force_run" != "true" ]]; then
	logSuccess "Name already matches the AD computer account"
	exitScript 0
elif [[ "$upper_current_name" == "$upper_ad_name" ]]; then
	logWarn "Name already correct, but forceRun is set - continuing anyway"
else
	logMe "Name doesn't match, renaming to the AD computer account"
fi

# Change the name locally and in Jamf
setComputerNames "$upper_ad_name"
updateJamfRecord "$upper_ad_name"
logMe ""

# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #
# Verification
# # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # # #

logMe "----------------------------------------------------------------" "banner"
logMe " Verification" "banner"
logMe "----------------------------------------------------------------" "banner"
logMe ""

# Double check all three names landed
logMe "Active Directory name: $ad_computer_name"
logMe "ComputerName:  $(/usr/sbin/scutil --get ComputerName 2>/dev/null)"
logMe "LocalHostName: $(/usr/sbin/scutil --get LocalHostName 2>/dev/null)"
logMe "HostName:      $(/usr/sbin/scutil --get HostName 2>/dev/null)"

####################################################################################################
#
# Exit
#
####################################################################################################

exitScript 0
