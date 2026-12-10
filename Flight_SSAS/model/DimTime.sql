SELECT TIME_ID,
       CRS_TIME,
       HOUR_NUM,
       RIGHT(N'0' + CONVERT(nvarchar(2), HOUR_NUM), 2) + N':' +
       RIGHT(N'0' + CONVERT(nvarchar(2), CRS_TIME % 100), 2) AS TIME_CAPTION,
       RIGHT(N'0' + CONVERT(nvarchar(2), HOUR_NUM), 2) + N':00' AS HOUR_CAPTION,
       CASE TIME_OF_DAY
            WHEN N'Sáng' THEN 1
            WHEN N'Trưa' THEN 2
            WHEN N'Chiều' THEN 3
            ELSE 4
       END AS TIME_BAND_KEY,
       CONVERT(nvarchar(20), TIME_OF_DAY) AS TIME_BAND_NAME
FROM dbo.DIM_TIME
