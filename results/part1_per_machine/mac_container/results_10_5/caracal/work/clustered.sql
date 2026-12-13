-- label: point_clustered
-- native: point employee_ssnum {v1}
SELECT * FROM employee_ssnum WHERE ssnum = {v1};
-- label: point_noindex
-- native: scan employee_ssnum * ssnumpermuted2 = {v1}
SELECT * FROM employee_ssnum WHERE ssnumpermuted2 = {v1};
-- label: range_clustered
-- native: range employee_ssnum {v1} {v2}
SELECT * FROM employee_ssnum WHERE ssnum BETWEEN {v1} AND {v2};
-- label: range_noindex
-- native: scan employee_ssnum * ssnumpermuted2 between {v1} {v2}
SELECT * FROM employee_ssnum WHERE ssnumpermuted2 BETWEEN {v1} AND {v2};
