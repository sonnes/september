export function Footer() {
  return (
    <footer className="border-t bg-background">
      <div className="mx-auto flex max-w-7xl flex-wrap flex-col gap-3 px-4 py-6 text-sm text-muted-foreground sm:flex-row sm:items-center sm:justify-between sm:px-6 lg:px-8">
        <p className="max-w-none sm:whitespace-nowrap">
          © {new Date().getFullYear()} September. Communication with fewer keystrokes.
        </p>
        <div className="flex shrink-0 flex-wrap items-center gap-6">
          <a
            href="/privacy-policy"
            className="focus-attention inline-flex min-h-11 items-center rounded-sm transition hover:text-foreground"
          >
            Privacy Policy
          </a>
          <a
            href="/terms-of-service"
            className="focus-attention inline-flex min-h-11 items-center rounded-sm transition hover:text-foreground"
          >
            Terms of Service
          </a>
          {/* Anchor links here give small screens a path to the sections — the
              hero nav hides Features/About below md. */}
          <a
            href="/#features"
            className="focus-attention inline-flex min-h-11 items-center rounded-sm transition hover:text-foreground"
          >
            Features
          </a>
          <a
            href="/#apps"
            className="focus-attention inline-flex min-h-11 items-center rounded-sm transition hover:text-foreground"
          >
            Browser &amp; Mac
          </a>
          <a
            href="/#privacy"
            className="focus-attention inline-flex min-h-11 items-center rounded-sm transition hover:text-foreground"
          >
            Privacy
          </a>
          <a
            href="/#about"
            className="focus-attention inline-flex min-h-11 items-center rounded-sm transition hover:text-foreground"
          >
            About
          </a>
          <a
            href="https://github.com/sonnes/september"
            target="_blank"
            rel="noopener noreferrer"
            className="focus-attention inline-flex min-h-11 items-center rounded-sm transition hover:text-foreground"
          >
            Source
          </a>
        </div>
      </div>
    </footer>
  );
}
