-- State metadata is populated by SSIS into dbo.DIM_AIRPORT from reference/airport_states.csv.
SELECT AIRPORT_ID,
       AIRPORT_CODE,
       CITY_NAME,
       CONVERT(nvarchar(2), STATE_CODE) AS STATE_CODE,
       CONVERT(nvarchar(100), STATE_NAME) AS STATE_NAME,
       CONVERT(nvarchar(100), RTRIM(LEFT(CITY_NAME, LEN(RTRIM(CITY_NAME)) - 4))) AS CITY_LABEL
FROM dbo.DIM_AIRPORT
