# Hướng dẫn sử dụng Excel PivotTable và Cube Browser 15 câu (Flight_SSAS)

Tất cả 15 câu truy vấn nghiệp vụ đã được tích hợp trực tiếp vào mô hình chính thức `Flight_SSAS` (`FlightCube` trên `localhost`), thống nhất trên một hệ thống hoàn chỉnh duy nhất.

## 1. Thành phần đã hợp nhất trong `Flight_SSAS`

- **SSAS Cube (`Flight_SSAS/FlightCube`):** chứa sẵn 16 base measures, 5 calculated measures và 15 Dynamic Named Sets `[Cau_01]` đến `[Cau_15]` trong thư mục hiển thị `Truy van 15 cau`.
- **Cube Browser Query Mode (`Flight_SSAS/queries_browser/Cau_01.mdx` .. `Cau_15.mdx`):** dùng để chạy trực tiếp trong Visual Studio Cube Browser khi thao tác kéo thả Design Mode không biểu diễn được Top N theo nhóm, điều kiện OR hoặc tập hợp phức hợp.
- **Bộ 15 truy vấn MDX độc lập (`Flight_SSAS/queries/01_*.mdx` .. `15_*.mdx`):** dùng cho SSMS MDX Query và kiểm chứng tự động bằng `verify_query_results.py`.
- **Excel PivotTable hoàn chỉnh (`Flight_SSAS/Excel_PivotTable_15_cau.xlsx`):** gồm 15 sheet `Cau_01` đến `Cau_15`, kết nối tới `localhost` / database `Flight_SSAS` / cube `FlightCube` (tên kết nối `FlightCube`).

## 2. Quy trình làm mới toàn bộ sau khi chạy lại SSIS

1. Thực thi gói SSIS `D:\OLAPSSIS\SSIS\SSIS\Package.dtsx` (tự động đọc `D:\OLAPSSIS\SSIS\flight_cleaned_50k.csv` UTF-8 và `Flight_SSAS\reference\airport_states.csv`, đồng thời tự động cấp lại quyền `SELECT` trên 6 bảng cho `NT SERVICE\MSSQLServerOLAPService`).
2. Chạy `powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\Flight_SSAS\scripts\Deploy-FlightSSAS.ps1` để deploy và Process Full `Flight_SSAS`.
3. Mở `Flight_SSAS\Excel_PivotTable_15_cau.xlsx`, chọn thẻ **Data → Refresh All** để cập nhật cả 15 bảng PivotTable trực tiếp từ `FlightCube`.
