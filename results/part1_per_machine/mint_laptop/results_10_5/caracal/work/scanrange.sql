-- label: key_1pct
-- native: keylt employee 109
SELECT * FROM employee WHERE hundreds2 < 109;
-- label: noindex_1pct
-- native: scan employee * longitude < 109
SELECT * FROM employee WHERE longitude < 109;
-- label: key_5pct
-- native: keylt employee 149
SELECT * FROM employee WHERE hundreds2 < 149;
-- label: noindex_5pct
-- native: scan employee * longitude < 149
SELECT * FROM employee WHERE longitude < 149;
-- label: key_10pct
-- native: keylt employee 199
SELECT * FROM employee WHERE hundreds2 < 199;
-- label: noindex_10pct
-- native: scan employee * longitude < 199
SELECT * FROM employee WHERE longitude < 199;
-- label: key_20pct
-- native: keylt employee 299
SELECT * FROM employee WHERE hundreds2 < 299;
-- label: noindex_20pct
-- native: scan employee * longitude < 299
SELECT * FROM employee WHERE longitude < 299;
-- label: key_40pct
-- native: keylt employee 499
SELECT * FROM employee WHERE hundreds2 < 499;
-- label: noindex_40pct
-- native: scan employee * longitude < 499
SELECT * FROM employee WHERE longitude < 499;
