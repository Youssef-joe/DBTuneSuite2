-- label: With DISTINCT
-- native: deptjoin distinct
SELECT DISTINCT ssnum FROM employee, techdept WHERE employee.dept = techdept.dept;
-- label: Without DISTINCT
-- native: deptjoin
SELECT ssnum FROM employee, techdept WHERE employee.dept = techdept.dept;
