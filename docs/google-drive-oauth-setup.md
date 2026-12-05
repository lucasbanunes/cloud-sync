# Google Drive OAuth Setup (Personal Mode)

This guide walks through creating your own Google Cloud OAuth **Client ID** and **Client Secret** for `rclone` using **Personal mode**, enabling the **Google Drive API**, and finding your credentials again later in Google Cloud Console.

> **UI language note:** All menu labels and steps below assume the Google Cloud Console interface is set to **English**.

---

## Why Use Personal Mode?

Using your own OAuth Client ID gives `rclone` dedicated Google Drive API quota instead of sharing `rclone`'s heavily throttled public client. On a personal `@gmail.com` account, Google Auth Platform's **Personal mode** is the cleanest option:

| Mode | Works on `@gmail.com`? | Who can authorize? | Maintenance & Warnings |
| :--- | :--- | :--- | :--- |
| **Internal** | No (Google Workspace / Cloud Identity only) | Members of the Workspace org | No publishing, no 7-day expiry |
| **Personal mode** | **Yes** (new project required) | **Strictly the single Google account that created it** | **No publishing, no test users, no 7-day token expiry, no unverified-app warning** |
| **External** | Yes | Test users (`Testing`) or anyone with your client credentials (`In production`) | `Testing` expires tokens every 7 days; `In production` requires branding fields and shows an unverified-app warning |

Key properties of **Personal mode**:
- **Locked exclusively to your Google account:** Any other account attempting to authorize your Client ID is blocked with a `client_user_mismatch` error.
- **No 7-day token expiration:** Refresh tokens do not expire weekly, so you do not need to publish the app or maintain a Test users list.
- **No unverified-app warning:** Login proceeds directly without the *"Google hasn't verified this app"* interstitial.
- **Requires a new project:** Google does not allow converting an existing External project to Personal mode.

---

## 1. Create the Personal Mode Project and `rclone` OAuth Client

Because Personal mode is not listed in the standard project-creation menus, open its onboarding page directly:

1. **Open the Personal mode onboarding page**  
   Go to [https://console.cloud.google.com/auth/overview/personal](https://console.cloud.google.com/auth/overview/personal) and verify that your personal `@gmail.com` account is selected in the top-right corner.
   - If this is your first Personal mode project, Google automatically prepares a new project (named `personal-mode-app` by default).
   - If a project selector appears, choose **Create a new project**.

2. **Configure the OAuth client as a Desktop app**
   - Set **Application type** to **Desktop app** (`rclone` uses a local loopback redirect that Desktop clients support automatically).
   - If a **Name** field is shown, enter `rclone`.
   - Leave **Use this client for an AI-powered agent** **unchecked**.
     > *Keep non-agent utilities like `rclone` on an unmarked client. Google locks the AI-agent flag permanently after creation.*

3. **Accept Terms and create the client**
   - Accept the **Terms of Service** (and User Data Policy if prompted), then click **Continue**.
   - Google creates the Personal mode project and opens the **OAuth client created** dialog.

4. **Save your Client ID and Client Secret immediately**
   > **Warning:** Google permanently hides the full **Client Secret** once you close this dialog. Copy both the **Client ID** (ending in `.apps.googleusercontent.com`) and the full **Client Secret** into your password manager—or click **Download JSON**—before dismissing the popup.  
   > Never commit downloaded `*client_secret*.json` files to Git (they are ignored by `.gitignore`).

---

## 2. Enable the Google Drive API

After closing the client creation popup, enable the Google Drive API on the new Personal mode project:

1. Confirm your Personal mode project (default: `personal-mode-app`) is selected in the top-left project picker.
2. Open the Google Drive API page directly:  
   [https://console.cloud.google.com/apis/library/drive.googleapis.com](https://console.cloud.google.com/apis/library/drive.googleapis.com)  
   *(Or open **APIs & Services -> Library** at [https://console.cloud.google.com/apis/library](https://console.cloud.google.com/apis/library) and search for **Google Drive API**.)*
3. Click **Enable**.
4. **Verify:** The page updates to show **API enabled** with a **Manage** button, and **Google Drive API** appears under **APIs & Services -> Enabled APIs & services**.

Your Personal mode credentials are now ready to enter during `rclone config` (see [README.md](../README.md#2-configure-the-google-drive-remote-gdrive) and the official [rclone Google Drive guide](https://rclone.org/drive/#making-your-own-client-id)).

---

## 3. Finding Your Client ID Again Later (and Rotating a Lost Client Secret)

If you set up another Linux machine later and need to look up your `rclone` OAuth credentials:

1. Open **Google Auth Platform -> Clients** directly:  
   [https://console.cloud.google.com/auth/clients](https://console.cloud.google.com/auth/clients)  
   *(Legacy fallback view — **APIs & Services -> Credentials**: [https://console.cloud.google.com/apis/credentials](https://console.cloud.google.com/apis/credentials))*
2. In the **top-left project dropdown**, select your Personal mode project (default name: **`personal-mode-app`**).
3. Click your **`rclone`** client in the list.
4. Copy the **Client ID** (displayed in full under **Additional information** / client details).

### What if you lost the Client Secret?

Google never shows the full **Client Secret** again after creation (only the last few characters are displayed). If you did not save it:

1. On the `rclone` client details page ([https://console.cloud.google.com/auth/clients](https://console.cloud.google.com/auth/clients)), scroll to **Client secrets**.
2. Click **+ Add secret** to generate a new secret and copy it immediately into your password manager.
3. Update your `gdrive` remote with the new secret via `rclone config` (edit `gdrive` -> `client_secret`) and verify access with `rclone lsd gdrive:`.
4. Once confirmed working, you can disable or delete the old secret entry in Console.

---

## Optional Note: Reusing the Personal Mode Project for Other Tools

You can reuse the same `personal-mode-app` project for other personal tools (including AI agents or MCP servers), **as long as you create a separate OAuth Client ID** under [Google Auth Platform -> Clients](https://console.cloud.google.com/auth/clients):
- Keep the **`rclone`** client with **Use this client for an AI-powered agent** **unchecked**.
- Create a distinct second client (with **Use this client for an AI-powered agent** checked and the relevant APIs enabled) for AI/MCP integrations.
