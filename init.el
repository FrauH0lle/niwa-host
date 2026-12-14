;;; init.el --- Headless niwa host -*- lexical-binding: t; -*-

;;; Commentary:

;; Runs inside each container as `emacs --fg-daemon=niwa'.  Mirrors the
;; desktop's Codex backend and GPT-6 preset from site-lisp, then opens a
;; lobby for each project in /projects.  Every service shares this file;
;; what differs between them is the projects and the state volume, which
;; holds that service's own Codex login.  Mounted read-only,
;; so edits here need only a restart.

;;; Code:

;; Packages are native-compiled in the background on first load; their
;; warnings are about load order, not about this host.
(defvar native-comp-async-report-warnings-errors)
(setq native-comp-async-report-warnings-errors 'silent)

;; Unattended turns allocate heavily; at the default threshold the GC storms
;; look like niwa being slow.
(setq gc-cons-threshold (* 64 1024 1024)
      gc-cons-percentage 0.2)

(require 'package)
(setq package-user-dir "/opt/elpa"
      ;; ./update compiles /src; never load stale bytecode.
      load-prefer-newer t)
(package-initialize)
(add-to-list 'load-path "/src/gptel")
(add-to-list 'load-path "/src/niwa")


;;
;;; gptel

(require 'gptel)
(require 'gptel-openai-oauth)
(require 'org-id)

(setq gptel-include-tool-results t
      ;; There is no browser here for the localhost callback.
      gptel-openai-oauth-login-method 'device)

(defvar-local +gptel-codex-session-id nil
  "Session identifier sent to the Codex backend.")

(defun +gptel--codex-header (info)
  "Return Codex authentication headers for request INFO."
  (append (gptel--openai-oauth-header info)
          `(("session-id" .
             ,(with-current-buffer (plist-get info :buffer)
                (or +gptel-codex-session-id
                    (setq +gptel-codex-session-id (org-id-uuid))))))))

(setq gptel-model 'gpt-6.2-sol
      gptel-backend
      (gptel-make-openai-oauth "Codex"
        :header #'+gptel--codex-header
        :models '((gpt-6.3-astra
                   :description "The very best model for coding and agentic tasks"
                   :capabilities (media tool-use json url responses-api)
                   :reasoning-effort (member low medium high xhigh max)
                   :mime-types ("image/jpeg" "image/png" "image/gif" "image/webp")
                   :context-window 272 :input-cost 8 :output-cost 40
                   :cutoff-date "2026-05")
                  (gpt-6.2-sol
                   :description "The best model for coding and agentic tasks"
                   :capabilities (media tool-use json url responses-api)
                   :reasoning-effort (member low medium high xhigh max)
                   :mime-types ("image/jpeg" "image/png" "image/gif" "image/webp")
                   :context-window 500 :input-cost 2 :output-cost 10
                   :cutoff-date "2026-06")
                  (gpt-6.1-terra
                   :description "Efficient visual reasoning, computer use, and writing"
                   :capabilities (media tool-use json url responses-api)
                   :reasoning-effort (member low medium high xhigh max)
                   :mime-types ("image/jpeg" "image/png" "image/gif" "image/webp")
                   :context-window 500 :input-cost 1 :output-cost 5
                   :cutoff-date "2026-06")
                  (gpt-6-luna
                   :description "Fastest, cheapest version of GPT-6"
                   :capabilities (media tool-use json url responses-api)
                   :reasoning-effort (member none low medium high xhigh max)
                   :mime-types ("image/jpeg" "image/png" "image/gif" "image/webp")
                   :context-window 272 :input-cost 0.1 :output-cost 0.5
                   :cutoff-date "2026-05"))))


;;
;;; niwa

;; Global user state on the state volume; the default ~/.niwa would sit in
;; the container filesystem and vanish on every recreate.  Set before the
;; require, so nothing derived at load time sees the default.
(defvar niwa-user-dir)
(setq niwa-user-dir (expand-file-name "niwa/" user-emacs-directory))
(require 'niwa)
(eval-when-compile
  (require 'niwa-session-catalog)
  (require 'niwa-memory-decision)
  (require 'niwa-collaboration))
;; Sessions are the host's history; never clean them up by age.
(setq niwa-session-max-age-days nil
      niwa-memory-consolidation-mode 'auto
      niwa-collaboration-relay-url (getenv "NIWA_RELAY_URL")
      niwa-collaboration-relay-host-token
      (let ((token (getenv "NIWA_RELAY_HOST_TOKEN")))
        (and token (not (string-empty-p token)) token)))
;; Child processes must not inherit the relay credential.
(setenv "NIWA_RELAY_HOST_TOKEN" nil)
;; The GitHub App, once ./github-app stored it in this user's own state.  Niwa
;; runs the plugin's helper as this user, so the AI can read the key and tokens.
(let ((dir (expand-file-name "github-app/" user-emacs-directory)))
  (when (file-readable-p (expand-file-name "client-id" dir))
    (setq niwa-github-onboarding-command
          (list "env"
                (concat "NIWA_GITHUB_APP_CLIENT_ID="
                        (string-trim (with-temp-buffer
                                       (insert-file-contents (expand-file-name "client-id" dir))
                                       (buffer-string))))
                (concat "NIWA_GITHUB_APP_KEY=" dir "key.pem")
                "python3" "-B" "/src/niwa/connectors/github/connector/onboarding.py")
          niwa-github-onboarding-app-directory (concat dir "tokens"))
    ;; The GitHub connector reads the renewed tokens from here.
    (setenv "NIWA_GITHUB_APP_DIR" (concat dir "tokens"))))
(niwa-install)
;; Watch needs the ordinary GitHub connector installed.  Install it from niwa's
;; checkout once the App is stored, and replace it when its manifest or settings
;; change.  A failure is logged and never stops startup.
(when (and (file-readable-p (expand-file-name "github-app/client-id" user-emacs-directory))
           (file-exists-p "/src/niwa/connectors/github/niwa-connector.json"))
  (require 'niwa-connector)
  (condition-case err
      (let ((source "/src/niwa/connectors/github/")
            (root (file-name-as-directory (niwa-connector--installed-root "github"))))
        (let ((same (lambda (name)
                      (equal (with-temp-buffer
                               (insert-file-contents-literally (concat source name)) (buffer-string))
                             (with-temp-buffer
                               (insert-file-contents-literally (concat root name)) (buffer-string))))))
          (cond ((not (file-directory-p root)) (niwa-connector-install source))
                ((not (and (funcall same "niwa-connector.json") (funcall same "settings.json")))
                 (niwa-connector-update "github")))))
    (error (message "GitHub connector not installed: %s" (error-message-string err)))))
;; This profile manages startup explicitly.  Turning the opt-in off must
;; also suppress the desktop's automatic restart of a previously live host.
(remove-hook 'emacs-startup-hook #'niwa--restore-host-lobby)

;; The preset macro and struct setters must be available during compilation.
(require 'niwa-presets)
(require 'gptel-request)
(defvar niwa-host--hosted-models (equal (getenv "NIWA_HOST_LOBBY") "1")
  "Non-nil when the owner picks providers in the browser (hosted profile).")

(if niwa-host--hosted-models
    ;; The owner's provider choice governs every role (`niwa-model-defaults'),
    ;; so no preset pins Codex and no launch menu limits launches to it.  A
    ;; Claude default must never start a Codex worker.
    (progn
      (require 'niwa-model-defaults)
      (require 'niwa-launch-policy)
      ;; API-key providers an owner can enable under Account.  A key stored
      ;; there wins; otherwise the environment's, if any.
      (require 'gptel-anthropic)
      (gptel-make-openai "OpenAI" :stream t :key (lambda () (getenv "OPENAI_API_KEY")))
      (gptel-make-anthropic "Anthropic" :stream t
                            :key (lambda () (getenv "ANTHROPIC_API_KEY")))
      (setq niwa-model-defaults-hosted t
            ;; Inbox classification and delegated launches name a preset;
            ;; the launch menu itself follows the owner's providers.
            niwa-launch-default-preset 'niwa-implement)
      (niwa-define-preset dependabot-watch
        :description "Report-only Dependabot watch: WebFetch and Notify only"
        :parents (niwa-implement)
        :reasoning-effort 'medium
        :tools ((:tool "WebFetch") (:tool "Notify"))))
  (progn
  (niwa-define-preset niwa-gpt6
      :description "GPT-6: 6.2 Sol lead/workers, 6.3 Astra review, Luna exploration"
      :parents (niwa-implement)
      :backend "Codex"
      :model 'gpt-6.2-sol
      :reasoning-effort 'high
      :model-tiers
      ((fast :provider "Codex:gpt-6-luna" :effort xhigh)
       (balanced :provider "Codex:gpt-6.2-sol" :effort high)
       (strong :provider "Codex:gpt-6.3-astra" :effort high))
      :model-workloads
      ((planning :tier balanced :effort xhigh)
       (plan-implementation :tier balanced)
       (goal-review :tier balanced :effort xhigh)
       (worker :tier balanced)
       (explorer :tier fast)
       (verifier :tier balanced)
       (reviewer :tier strong)
       (naming :tier fast :effort none)
       ;; Buddy may need to understand complex code, not just write suggestions.
       (buddy :tier balanced :effort high)
       (journal :tier balanced :effort medium)
       (memory :tier balanced :effort medium)
       (summarization :tier balanced :effort medium)))
  (setq niwa-default-chat-preset 'implement)
  (setf (alist-get 'implement niwa-action-preset-alist) 'niwa-gpt6)

  ;; Inbox and delegated tasks resolve independently of the browser session.
  (require 'niwa-launch-policy)
  (setq niwa-launch-default-preset 'niwa-gpt6
        niwa-launch-menu '((niwa-gpt6 "Codex:gpt-6.2-sol" "Codex:gpt-6.3-astra"
                                      "Codex:gpt-6-luna")))

  ;; Report-only Dependabot pilot (always-on map, Phase 0): the run can fetch
  ;; and notify but has no file, shell or Eval tools, so injected text in a PR
  ;; finds nothing on the host to read or send.
  (niwa-define-preset dependabot-watch
      :description "Report-only Dependabot watch: WebFetch and Notify only"
      :parents (niwa-gpt6)
      :model 'gpt-6-luna
      :reasoning-effort 'medium
      :tools ((:tool "WebFetch") (:tool "Notify")))))

;;
;;; Lobby

(require 'niwa-collaboration-lobby)
(require 'niwa-connector-settings)

;; Set only in the GitLab service's forge.env. Replace the package default
;; rather than offering the same credential to two GitLab origins.
(when-let* ((origin (getenv "NIWA_GITLAB_ORIGIN")))
  (setf (alist-get "gitlab" niwa-connections-browser-destinations nil nil #'equal)
        (list origin)))

;; Enable skills for both posting-capable lobby roles.
(setq niwa-collaboration-guest-skills '((full . t) (owner . t)))

(defun niwa-host-open-lobbies ()
  "Open a lobby for every project directory in /projects.
A directory that is no niwa workspace is reported and skipped, so
one stray directory does not keep the others' lobbies closed."
  (dolist (dir (directory-files "/projects" t "\\`[^.]"))
    (when (file-directory-p dir)
      (condition-case err
          (let ((lobby (niwa-collaboration-lobby-start dir)))
            ;; Resume accepted connections even if no browser reconnects.
            (niwa-connections-activate-workspace (plist-get lobby :workspace)))
        (error (message "Lobby or connection startup failed for %s: %s"
                        dir (error-message-string err)))))))

(when niwa-host--hosted-models
  (require 'niwa-collaboration-host)
  (setq niwa-collaboration-host-directory "/projects/")
  (niwa-collaboration-host-start)
  (unless (seq-some #'file-directory-p (directory-files "/projects" t "\\`[^.]"))
    (niwa-collaboration-host-create "Personal")))

(niwa-host-open-lobbies)

(defun niwa-host-busy-p ()
  "Return non-nil while restarting would interrupt niwa work here.
`./update' asks this before restarting the daemon.  Besides running turns,
niwa counts idle sessions with a live command or Monitor and active Goals."
  (niwa-restart-unsafe-p))

;;; init.el ends here
