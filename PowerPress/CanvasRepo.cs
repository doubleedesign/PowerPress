namespace PowerPress;

public class CanvasRepo {
	private readonly LocalSiteConfig config;
	private readonly FileHandler fileHandler;
	private readonly Logger logger = new();
	private readonly PowerShellBridge ps = new();

	public CanvasRepo(LocalSiteConfig config) {
		this.config = config;
		this.fileHandler = new FileHandler();
		this.fileHandler.SetConfig(config);
	}

	public void Init() {
		if (!Directory.Exists(this.config.SiteDir)) {
			this.logger.ErrorMessage($"Site directory does not exist: {this.config.SiteDir}");
			Environment.Exit(1);
		}

		Directory.SetCurrentDirectory(this.config.SiteDir);
		this.logger.DebugMessage($"Working from {Directory.GetCurrentDirectory()}");

		this.Clone();
		this.ConfirmRepoCloned();
		this.CleanupAfterClone();
	}

	private void Clone() {
		if (Directory.Exists("C:/Users/leesa/PhpStormProjects/wordpress-canvas")) {
			this.CloneFromLocal();
			return;
		}

		this.logger.WarningMessage("Template repository not found locally");
		this.CloneFromRemote();
	}

	private void CloneFromLocal() {
		if (!Directory.Exists("C:/Users/leesa/PhpStormProjects/wordpress-canvas")) {
			return;
		}

		this.logger.InfoMessage("Cloning template repository from local directory");
		// Note: the dot in the args clones the contents directly in, so we don't get a wordpress-canvas folder inside the project folder
		this.ps.RunProcess("git", "clone C:/Users/leesa/PhpStormProjects/wordpress-canvas .", this.config.SiteDir);
	}

	private void CloneFromRemote() {
		// Clone template repo into the site directory
		// Note: the dot in the args clones the contents directly in, so we don't get a wordpress-canvas folder inside the project folder
		this.logger.InfoMessage("Cloning template repository from GitHub");
		this.ps.RunProcess("git", "clone https://github.com/doubleedesign/wordpress-canvas .", this.config.SiteDir);
	}

	private void ConfirmRepoCloned() {
		// Confirm successful clone
		if (Directory.Exists(Path.Combine(this.config.SiteDir, ".git"))) {
			this.logger.SuccessMessage("Successfully cloned template repository into site directory");
			return;
		}

		this.logger.ErrorMessage("Failed to clone template repository into site directory");
		Environment.Exit(1);
	}

	private void CleanupAfterClone() {
		// Delete template repo's git directory and some other files we don't need or are going to refresh anyway
		string[] toDelete = [".git", "sql", "composer.lock", "composer.dev.lock", "app/wp-content/uploads"];
		foreach (string item in toDelete) {
			string path = Path.Combine(this.config.SiteDir, item);
			this.fileHandler.MoveToRecycleBin(path);
		}
	}
}