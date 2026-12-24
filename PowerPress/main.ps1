param(
	[string]$SiteName,
	[switch]$Debug,
	[switch]$Dev,
	[switch]$Help
)

# =============================================================================================================== #
# Check .NET prerequisites
Import-Module $PSScriptRoot\DotNetChecks.psm1
Test-Dotnet-Prerequisites

# Store location the script was called from
$scriptLocation = Get-Location

# Make sure site name was provided and show help if not
if ($Help -or [string]::IsNullOrEmpty($SiteName)) {
	$Logger.DisplaySectionHeader("PowerPress Help")
	Write-Host "Usage:" -ForegroundColor Cyan
	Write-Host "`tpowerpress site-name" -ForegroundColor Gray
	Write-Host "`nArguments:" -ForegroundColor Cyan
	Write-Host "`tsite-name `t The kebab-case name of your site." -ForegroundColor Gray
	Write-Host "`nOptions:" -ForegroundColor Cyan
	Write-Host "`t-Debug `t`t PowerPress debug mode. Additional debug information will be displayed during setup." -ForegroundColor Gray
	Write-Host "`t-Dev `t`t Double-E Design developer mode. PowerPress will use composer.dev.json from the Canvas repo and `n`t`t`t Composer will symlink local copies of Double-E Design packages instead of downloading them from Packagist or GitHub. `n`t`t`t Intended for for developing and testing changes to those packages." -ForegroundColor Gray
	Write-Host ""
	$Logger.DisplaySectionFooter()
	exit 0
}


# If the -Debug flag is set, set the environment variable
if ($Debug) {
	$env:POWERPRESS_DEBUG = "1"
	Write-Host "✔  PowerPress debug mode enabled" -ForegroundColor Green
}

# If the -Dev flag is set, set the environment variable
if ($Dev) {
	$env:POWERPRESS_DEV = "1"
	Write-Host "✔  Dev mode enabled for site setup" -ForegroundColor Green
}

# Load compiled C# classes
Import-Module $PSScriptRoot\ClassLoader.psm1
Import-Classes

# Create instances of the classes we need to use throughout the script that do not need the local site config passed in at construction
$Logger = [PowerPress.Logger]::new()
$UI = [PowerPress.UserInput]::new()
$DepsHandler = [PowerPress.Dependencies]::new()
$CredsHandler = [PowerPress.BitwardenHandler]::new()
$FileHandler = [PowerPress.FileHandler]::new()


# =============================================================================================================== #
$Logger.DisplaySectionHeader("Welcome to PowerPress")
Write-Host "PowerPress is a PowerShell utility to set up Composer-managed WordPress sites `nfor local development on Windows machines." -ForegroundColor Gray
Write-Host "`nOut of the box, it can be used for new sites or for updating existing sites to `nuse Double-E Design's current tooling and base suite of plugins." -ForegroundColor Gray
Write-Host "`nPowerPress is open source. You can find the latest documentation, report issues, `ncontribute fixes and improvements, and/or fork the repo to modify it to suit your needs." -ForegroundColor Gray
Write-Host "Repo URL: https://github.com/doubleedesign/powerpress" -ForegroundColor Gray
Write-Host "`nPress 'Enter' to start." -ForegroundColor Cyan
do {
	$key = [Console]::ReadKey("noecho")
} while ($key.Key -ne "Enter")
$Logger.DisplaySectionFooter()

# Check dependencies and PHP extensions before doing anything else
$Logger.DisplaySectionHeader("Prerequisites")
$DepsHandler.CheckDependencies()
$DepsHandler.CheckPermissions()

# BitWarden CLI is treated a little differently than other dependencies because we need to check env variables as well as the command,
# and it makes sense to log in at the same time to avoid checking "can access Bitwarden" multiple times
# TODO: Maybe move this so whether to confirm is more intuitive
$useBitwarden = $CredsHandler.MaybeLogIn($true)
$Logger.DisplaySectionFooter()

# =============================================================================================================== #
# TODO: Setup types:
# - Completely new
# - Import and update existing site using Canvas repo, Composer, etc
# - Import existing Composer-managed site as-is
# - Import existing non-Composer-managed site as-is
# $Logger.DisplaySectionHeader("Setup type");


# =============================================================================================================== #
# TODO: Split out this bit and others as applicable, for new site vs imported 
$Logger.DisplaySectionHeader("Base Config");
$username = $env:USERNAME

$ProductionUrl = $UI.PromptForText("Enter the production URL for this site (without https://)", "")

$defaultProjectsDir = "C:\Users\$username\ClientSites"
$PROJECTS_DIR = $UI.PromptForText("Enter the path to your website projects directory", $defaultProjectsDir)
$SiteDir = Join-Path $PROJECTS_DIR $SiteName
$Logger.InfoMessage("Site directory will be: $SiteDir");

# If directory exists, prompt to delete or exit
$continue = $FileHandler.MaybeDeleteFolder($SiteDir, "Directory $SiteDir already exists. Do you want to delete it and start fresh?")
if (-not $continue) {
	$Logger.WarningMessage("Cannot initialise new site because there is an existing directory at $SiteDir.");
	$Logger.WarningMessage("Exiting script.");
	exit 1
}
$continue = $FileHandler.MaybeCreateFolder($SiteDir)
if (-not $continue) {
	$Logger.ErrorMessage("Failed to create site directory. Exiting script.");
	exit 1
}
$Logger.DisplaySectionFooter()


# =============================================================================================================== #
$Logger.DisplaySectionHeader("Database")
$dbHost = $UI.PromptForText("Enter local database hostname", "127.0.0.1")
$dbPort = $UI.PromptForText("Enter local database server port", "3309")
$dbUser = $UI.PromptForText("Enter local database username", "root")
$dbPass = $UI.PromptForText("Enter local database password", "")

# Save config as a global object so it can be easily passed around to different functions in modules called after its creation
$SiteConfig = [PowerPress.LocalSiteConfig]::new(
	$SiteName,
	$SiteDir,
	$ProductionUrl,
	$dbHost,
	$dbPort,
	$dbUser,
	$dbPass
)

$importExistingDb = $UI.PromptForYesOrNo(
	"Do you want to import an existing database from a SQL file?",
	"Yes, I want to import an existing database",
	"No, set up as a new install",
	$false
);

if (-not $importExistingDb) {
	$AdminEmail = $UI.PromptForText("Enter the admin email for this site", "leesa@doubleedesign.com.au")
	$SiteConfig.AddWordPressAdmin($AdminEmail)
}

# Output all the config values for info and debugging
$Logger.InfoMessage("`nFinal configuration:");
$Logger.DisplayJsonTable($SiteConfig.GetJsonString())
if ($importExistingDb) {
	$Logger.WarningMessage("The site name will be overridden by your database import")
}

# Now that the config is ready, we can instantiate the database handler
$DbHandler = [PowerPress.DatabaseHandler]::new($SiteConfig)
# ...and update the file handler with the config
$FileHandler.SetConfig($SiteConfig)

# Handle database creation and import as required
if ($importExistingDb) {
	$DbHandler.MaybeDropDb($true)
	$DbHandler.MaybeCreateDb()
	try {
		$DbHandler.MaybeImportData()
		# Note: We can't do the find-and-replace yet because we're using WP-CLI for that, which means we need to wait until WordPress is available
	}
	catch {
		$Logger.ErrorMessage("Database import failed with error: $( $_.Exception.Message )");
		if ($_.Exception.InnerException) {
			$Logger.ErrorMessage("Inner exception: $( $_.Exception.InnerException.Message )");
		}
		exit 1
	}
}
else {
	$DbHandler.MaybeDropDb()
	$DbHandler.MaybeCreateDb()
}
$Logger.DisplaySectionFooter()


# =============================================================================================================== #
$Logger.DisplaySectionHeader("Installation")
$Canvas = [PowerPress.CanvasRepo]::new($SiteConfig)
$Composer = [PowerPress.ComposerHandler]::new($SiteConfig)
$WpHandler = [PowerPress.WordPressHandler]::new($SiteConfig)

$Canvas.Init()
$Composer.Init()
$Composer.RunInstall()
$WpHandler.UpdateConfig()

if ($importExistingDb) {
	$WpHandler.UpdateSiteUrl($SiteConfig.ProductionUrl, $SiteConfig.SiteUrl)
}
else {
	$WpHandler.RunInstall()
	$WpHandler.ActivateTheme("client-theme")
}

$WpHandler.RunPostinstallCleanup()
$Logger.DisplaySectionFooter()


# =============================================================================================================== #
$Logger.DisplaySectionHeader("Plugins, Themes, and Uploads")

# Add ACF Pro
$defaultAcfProPath = "C:\Users\$username\PhpStormProjects\advanced-custom-fields-pro"
$acfProPath = $UI.PromptForText("Enter the path to your local copy of the Advanced Custom Fields Pro plugin", $defaultAcfProPath)
$WpHandler.CopyPluginFromLocalPath($acfProPath, $True)

# Optionally import wp-content from an existing backup
$importContentChoice = $UI.PromptForYesOrNo(
	"Do you want to import plugins, themes, and uploads from an existing wp-content folder?",
	"Yes, I want to import wp-content from an existing site backup",
	"No, this is a new site install",
	$false
);
$importingWpContent = $importContentChoice -eq $true
if ($importingWpContent) {
	$pathToContent = $UI.PromptForText("Enter the full path to the wp-content folder you want to import from: ")
	$pathToContent = $pathToContent.Trim('"')
	if (-not (Test-Path $pathToContent)) {
		$Logger.WarningMessage("Path not found: $pathToContent. Skipping wp-content import.");
	}
	else {
		$pluginsToImport = Get-ChildItem -Path (Join-Path $pathToContent "plugins") -Directory
		foreach ($plugin in $pluginsToImport) {
			$WpHandler.CopyPluginFromLocalPath($plugin.FullName)
		}

		$themesToImport = Get-ChildItem -Path (Join-Path $pathToContent "themes") -Directory
		foreach ($theme in $themesToImport) {
			$WpHandler.CopyThemeFromLocalPath($theme.FullName)
		}

		# Copy uploads folder if it exists in the backup
		$sourceUploadsPath = Join-Path $pathToContent "uploads"
		$WpHandler.CopyUploadsFromLocalPath($sourceUploadsPath)
	}
}

# If the plugins directory now contains certain things, remove things that are not compatible or duplicate the functionality
$folderMap = @{
	"classic-editor" = @("comet-plugin-blocks", "comet-calendar")
	"gravity-forms" = @("ninja-forms", "doublee-ninja-markup")
	"autodescription" = @("yoast-seo")
	"simply-disable-comments" = @("disable-comments")
}
foreach ($triggerFolder in $folderMap.Keys) {
	foreach ($conflictingFolder in $folderMap[$triggerFolder]) {
		$WpHandler.MaybeRemovePlugin($triggerFolder, $conflictingFolder);
	}
}

# If a theme was not imported, create a new child theme
if (-not $importingWpContent) {
	$WpHandler.CreateAndActivateChildTheme()
}

# Activate plugins in the appropriate order (accounting for dependencies some of them have)
# Note: Comet Calendar is not auto-activated because not all sites require it. It should be either activated or deleted after setup.
$plugins = @(
	"doublee-local-dev",
	"acf-advanced-image-field",
	"ninja-forms",
	"doublee-ninja-markup",
	"autodescription",
	"simply-disable-comments",
	"doublee-breadcrumbs"
)
$Logger.InfoMessage("Activating plugins");
$plugins | ForEach-Object { $WpHandler.MaybeActivatePlugin($_) }

# Handle ACF Pro licence activation
$defaultAcfProKey = [Environment]::GetEnvironmentVariable("ACF_PRO_KEY", "User")
if ( [string]::IsNullOrEmpty($defaultAcfProKey)) {
	$acfProKey = $UI.PromptForText("Enter your ACF Pro Developer licence key")
}
else {
	$acfProKey = $defaultAcfProKey
	$Logger.InfoMessage("Using ACF Pro licence key from user environment variables: $defaultAcfProKey");
}
if (-not [string]::IsNullOrEmpty($acfProKey)) {
	$WpHandler.DangerouslyRunFunction("acf_pro_activate_license", @($acfProKey, $true, $true)) | Out-Null

}
else {
	$Logger.WarningMessage("ACF Pro licence key is empty. Skipping licence acivation.");
}

# Default Ninja Forms settings
Set-Location $SiteConfig.WpDir
wp plugin is-active ninja-forms
$ninjaFormsActive = $LASTEXITCODE -eq 0
$Logger.InfoMessage("Ninja Forms active: $ninjaFormsActive");
if ($ninjaFormsActive) {
	$Logger.InfoMessage("Setting default Ninja Forms settings");
	$WpHandler.RunCliCommand("option patch insert ninja_forms_settings date_format 'd/m/Y'")
	$WpHandler.RunCliCommand("option patch insert ninja_forms_settings currency 'AUD'")
	$WpHandler.RunCliCommand("option patch insert ninja_forms_settings show_welcome '0'")
	$WpHandler.RunCliCommand("option patch insert ninja_forms_settings disable_admin_notices 1")
	$WpHandler.RunCliCommand("option patch insert ninja_forms_settings builder_dev_mode '1'")
	$WpHandler.RunCliCommand("option patch insert ninja_forms_settings opinionated_styles ''")
}
$Logger.DisplaySectionFooter()


# =============================================================================================================== #
$Logger.DisplaySectionHeader("IDE and Deployment")
$PhpStormConfigHandler = [PowerPress.PhpStormHandler]::new($SiteConfig)
$PhpStormConfigHandler.UpdateWorkspaceConfig()
$PhpStormConfigHandler.UpdateDeploymentConfig()
$Logger.DisplaySectionFooter()


# =============================================================================================================== #
$Logger.DisplaySectionHeader("Documentation")
$FileHandler.UpdateProjectReadme()
$Logger.DisplaySectionFooter()


# =============================================================================================================== #
$Logger.DisplaySectionHeader("Local web server")
$Logger.InfoMessage("Registering site in Laravel Herd");
Set-Location $SiteConfig.WpDir
herd link $SiteConfig.SiteSlug
herd secure $SiteConfig.SiteSlug
$Logger.DisplaySectionFooter()


# =============================================================================================================== #
$Logger.DisplaySectionHeader("Version control")
# TODO: For existing sites, check if it is already a Git repo before doing this; if it is commit changes instead 
Set-Location $SiteConfig.SiteDir
# Ignore "LF will be replaced by CRLF the next time Git touches it" warnings
$env:GIT_CONFIG_PARAMETERS = "'core.safecrlf=false'"
git init
git add .
git commit -m "Set up site from WordPress Canvas template using PowerPress"
$Logger.DisplaySectionFooter()

# =============================================================================================================== #
$Logger.DisplaySectionHeader("Project theme scaffolding")
$scaffoldTheme = $UI.PromptForYesOrNo(
	"Do you want to scaffold project theme?",
	"Yes, run the setup script for the client-theme boilerplate",
	"No, I will handle the theme setup manually",
	$false
);
if ($scaffoldTheme) {
	Set-Location $SiteConfig.WpDir
	$themeSetupScript = Join-Path $SiteConfig.WpDir "wp-content\themes\client-theme\setup.ps1"
	if (-not (Test-Path $themeSetupScript)) {
		$Logger.WarningMessage("Theme setup script not found at $themeSetupScript. Skipping theme scaffolding.");
	}
	else {
		& $themeSetupScript
		$themes = Get-ChildItem -Path (Join-Path $SiteConfig.WpDir "wp-content\themes") -Directory
		# Find the theme that is not comet-canvas-blocks
		$scaffoldedTheme = $themes | Where-Object { $_.Name -ne "comet-canvas-blocks" } | Select-Object -First 1
		if ($null -eq $scaffoldedTheme) {
			$Logger.WarningMessage("No scaffolded theme found after running the setup script. Skipping theme activation.");
		}
		else {
			$WpHandler.ActivateTheme($scaffoldedTheme.Name)
		}
	}
}

# =============================================================================================================== #
$Logger.DisplaySectionHeader("Setup complete")
$credentialsSaved = $False
if (-not $importExistingDb -and $useBitwarden) {
	$credentialsSaved = $CredsHandler.MaybeSaveCredentials($SiteConfig:SiteName, $SiteConfig:SiteUrl, $SiteConfig.AdminUser, $SiteConfig.AdminPassword)
	$CredsHandler.MaybeLogOut()
	# TODO: If using Bitwarden but with an imported db, look up the credentials of the production URL and save them for the local URL
}
$siteUrl = $SiteConfig.SiteUrl
Write-Host "Admin URL:`t $siteUrl/wp-admin" -ForegroundColor Cyan
if (-not $importExistingDb) {
	$config = $SiteConfig.GetJsonString()
	# Convert to JSON object
	$config = $config | ConvertFrom-Json
	# Add additional properties for display
	$config | Add-Member -MemberType NoteProperty -Name "Active theme" -Value $SiteConfig.ActiveTheme
	# Then back to string for display
	$config = $config | ConvertTo-Json
	$Logger.DisplayJsonTable($config)
}

Write-Host "You might still need to:" -ForegroundColor Cyan
Write-Host "`t - Update README.md with project-specific details" -ForegroundColor Cyan
Write-Host "`t - Enter your FTP username and password in PhpStorm's deployment settings" -ForegroundColor Cyan
if (-not $importExistingDb -and -not $credentialsSaved) {
	$adminUser = $SiteConfig.AdminUser
	$adminPassword = $SiteConfig.AdminPassword
	Write-Host "`t - Save your admin username and password ( $adminUser | $adminPassword ) to your password manager or another safe location" -ForegroundColor Cyan
}
if (-not $importingWpContent) {
	Write-Host "`t - Create a project plugin for custom post types, taxonomies, and other functionality" -ForegroundColor Cyan
	Write-Host "`t   Template: https://github.com/doubleedesign/wp-plugin-template" -ForegroundColor Cyan
}
else {
	Write-Host "`t - Add imported plugins to composer.json" -ForegroundColor Cyan
	Write-Host "`t 	 Tip: WP.org repo plugins can be installed from https://wpackagist.org/" -ForegroundColor Cyan
	# TODO: Only show this if the imported wp-content did have Yoast
	Write-Host "`t - Migrate Yoast SEO data to The SEO Framework" -ForegroundColor Cyan
}
Write-Host "`t - Set up your SEO Framework configuration" -ForegroundColor Cyan
Write-Host "`t - Double-check your permalink settings" -ForegroundColor Cyan
Write-Host "`t - Check that the Laravel Pint config in PhpStorm points to an appropriate pint.json file, and it is present" -ForegroundColor Cyan
Write-host "`t   (otherwise it will default to other rules and braces will be wrong!" -ForegroundColor Cyan
Write-Host "`t - Enable SCSS and JS file watchers for the project theme" -ForegroundColor Cyan
Write-Host "`t - Ensure SCSS and JS file watchers are NOT enabled for in-house plugins if not using local dev versions" -ForegroundColor Cyan
Write-Host "`t   as everything should already be properly compiled" -ForegroundColor Cyan
if ($Dev) {
	Write-Host "`t - Remember to clear out dev dependencies in symlinked plugins before deployment" -ForegroundColor Cyan
}
$Logger.DisplaySectionFooter()

# =============================================================================================================== #
Set-Location $SiteConfig.SiteDir
Start-Process "$siteUrl/wp-admin"

try {
	$phpStormPath = "C:\Users\$username\AppData\Local\Programs\PhpStorm\bin\phpstorm64.exe"
	Start-Process $phpStormPath $SiteConfig.SiteDir
}
catch {
	$Logger.WarningMessage("Could not automatically open the project in PhpStorm :(");
}