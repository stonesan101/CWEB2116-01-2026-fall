-- Test insert. Run as app_owner or admin.
USE app_db;

-- Insert the card
INSERT INTO objects (label, display_name, category, description, attributes)
VALUES (
	'eevee-snorlax-gx-sm-p-297',
	'Eevee & Snorlax-GX',
	'Pokémon Card',
	'Japanese Special Full Art TAG TEAM promo from Sun & Moon Promos.',
	JSON_OBJECT(
		'set', 'Sun & Moon Promos',
		'number', '297/SM-P',
		'language', 'Japanese',
		'rarity', 'Promo',
		'type', 'Colorless',
		'hp', 270,
		'stage', 'Basic',
		'tag_team', TRUE,
		'illustrator', 'Tomokazu Komiya'
	)
);

-- Get the card
SELECT id, label, display_name, category,
	attributes->>'$.number' AS number,
	attributes->>'$.hp' AS hp,
	attributes->>'$.type' AS type
FROM objects
WHERE label = 'eevee-snorlax-gx-sm-p-297';