"""Source registry. Cite in content with {{c:key}} or {{c:key1,key2}}; numbers follow order of first citation.
Entry: key -> (title as published, publisher or author, date YYYY-MM-DD | YYYY-MM | YYYY, URL).
Use "YYYY-MM" for living documentation and say in the appendix when it was read. Keep entries you read but did not cite:
they are listed as "Also consulted"."""
SOURCES = {
    "vendor-docs": ("Product A documentation: architecture overview", "Product A docs", "2026-11", "https://example.com/docs/architecture"),
    "vendor-blog": ("How we built Product A's agent loop", "Product A engineering blog", "2026-06-02", "https://example.com/blog/agent-loop"),
    "bench": ("Benchmark leaderboard, version 2", "Benchmark maintainers", "2026-10", "https://example.com/leaderboard/v2"),
    "press-usage": ("Product B passes 5 million weekly users", "Example News", "2026-07-14", "https://example.com/news/product-b-users"),
    "survey": ("Developer survey 2026: results", "Survey publisher", "2026-10-06", "https://example.com/survey-2026"),
    "essay": ("What we learned building agents for a year", "A. Practitioner", "2026-04-19", "https://example.com/essay"),
    "our-readme": ("Our product README (main, commit abc1234)", "Our repository", "2026-11-30", "https://example.com/our/repo"),
    "read-not-cited": ("A page that was read but not cited", "Some publisher", "2026-05", "https://example.com/other"),
}
