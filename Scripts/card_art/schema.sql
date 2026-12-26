CREATE TABLE IF NOT EXISTS images (
    sha256 TEXT PRIMARY KEY,
    format TEXT NOT NULL, width INTEGER NOT NULL, height INTEGER NOT NULL,
    size_bytes INTEGER NOT NULL, data BLOB NOT NULL,
    CHECK(length(data) = size_bytes)
);

CREATE TABLE IF NOT EXISTS sources (
    url TEXT PRIMARY KEY, sha256 TEXT REFERENCES images, error TEXT,
    checked_at TEXT DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE IF NOT EXISTS gallery (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    url TEXT NOT NULL, sha256 TEXT NOT NULL, imported_at TEXT DEFAULT CURRENT_TIMESTAMP,
    original_json TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS issuers (
    id INTEGER PRIMARY KEY,
    issuer_key TEXT NOT NULL UNIQUE,
    name TEXT NOT NULL, english_name TEXT, region TEXT NOT NULL,
    province TEXT, tag TEXT, parent_name TEXT
);

CREATE TABLE IF NOT EXISTS cards (
    id INTEGER PRIMARY KEY,
    issuer_id INTEGER NOT NULL REFERENCES issuers,
    name TEXT NOT NULL, type TEXT NOT NULL, organization TEXT, tier TEXT,
    bin TEXT, number_length TEXT, currencies TEXT, description TEXT, benefit TEXT
);
CREATE INDEX IF NOT EXISTS by_issuer_type ON cards(issuer_id, type);
CREATE INDEX IF NOT EXISTS by_bin ON cards(bin);
CREATE INDEX IF NOT EXISTS by_region_name ON issuers(region, name);

CREATE TABLE IF NOT EXISTS card_images (
    card_id INTEGER NOT NULL REFERENCES cards,
    role TEXT NOT NULL CHECK(role IN ('front', 'back', 'alt')),
    position INTEGER NOT NULL,
    url TEXT NOT NULL REFERENCES sources,
    PRIMARY KEY (card_id, role, position)
);
CREATE INDEX IF NOT EXISTS by_source ON card_images(url);

-- A missing image must never hide a card or an alternate from an audit.
CREATE VIEW IF NOT EXISTS card_art AS
SELECT ci.card_id, ci.role, ci.position, ci.url, s.error,
       i.sha256, i.format, i.width, i.height, i.size_bytes
FROM card_images ci JOIN sources s ON s.url = ci.url
LEFT JOIN images i ON i.sha256 = s.sha256;

CREATE VIEW IF NOT EXISTS card_catalog AS
SELECT c.id, b.region, b.province, b.name AS issuer, c.name, c.type,
       c.organization, c.tier, c.bin, c.number_length, c.currencies,
       c.description, c.benefit, a.url AS image_url, a.sha256,
       a.format, a.width, a.height, a.size_bytes
FROM cards c JOIN issuers b ON b.id = c.issuer_id
LEFT JOIN card_art a ON a.card_id = c.id AND a.role = 'front';

CREATE VIEW IF NOT EXISTS cn_bank_cards AS
SELECT * FROM card_catalog WHERE region = 'CN' AND type IN ('Debit', 'Credit');
