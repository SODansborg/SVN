Work flow



Here's how the complete system works, layer by layer.
The application has three tiers: your browser on your office PC, an Apache web server on the SVN server (already running), and a PowerShell HTTP listener also on the SVN server that executes VisualSVN cmdlets. Apache originally wasn't needed because mod_proxy wasn't available, so the PowerShell listener now handles everything directly on port 9876 — both serving the dashboard HTML and executing all API calls.






Now here's the full request lifecycle — what happens step by step when you click a button in the dashboard:






Finally, here are all the files and where each one lives on the server:




Here's a summary of how everything ties together:
api.ps1 is the heart of the system. It starts at boot via Windows Task Scheduler (running as SYSTEM), binds to port 9876 on all interfaces, and does two jobs: serves dashboard.html when you browse to /dashboard, and handles all /api/* calls when the dashboard sends form data. Every API call sanitises its inputs with Guard(), resolves VisualSVN objects (repos, users, groups) from the module, executes the appropriate cmdlet, and returns a JSON response that appears in the console panel. The Windows Firewall rule ensures only internal network IPs can reach port 9876 — nothing is exposed to the internet.
<img width="1503" height="3985" alt="image" src="https://github.com/user-attachments/assets/053f6353-7c13-4eb6-922f-5f5a8213d99b" />
