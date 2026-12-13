-- label: key_1pct
-- native: keylt employee 1099
SELECT * FROM employee WHERE hundreds2 < 1099;
-- label: noindex_1pct
-- native: scan employee * longitude < 1099
SELECT * FROM employee WHERE longitude < 1099;
-- label: key_5pct
-- native: keylt employee 5099
SELECT * FROM employee WHERE hundreds2 < 5099;
-- label: noindex_5pct
-- native: scan employee * longitude < 5099
SELECT * FROM employee WHERE longitude < 5099;
-- label: key_10pct
-- native: keylt employee 10099
SELECT * FROM employee WHERE hundreds2 < 10099;
-- label: noindex_10pct
-- native: scan employee * longitude < 10099
SELECT * FROM employee WHERE longitude < 10099;
-- label: key_20pct
-- native: keylt employee 20099
SELECT * FROM employee WHERE hundreds2 < 20099;
-- label: noindex_20pct
-- native: scan employee * longitude < 20099
SELECT * FROM employee WHERE longitude < 20099;
-- label: key_40pct
-- native: keylt employee 40099
SELECT * FROM employee WHERE hundreds2 < 40099;
-- label: noindex_40pct
-- native: scan employee * longitude < 40099
SELECT * FROM employee WHERE longitude < 40099;
