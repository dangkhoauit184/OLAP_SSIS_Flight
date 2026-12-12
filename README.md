# Flight Data Warehouse — SSIS và SSAS

Project SSIS nạp CSV chuyến bay năm 2024 vào `Flight_DW`, phục vụ xây cube SSAS. File CSV đi kèm có **50.142 bản ghi, 366 ngày, mỗi ngày 137 bản ghi và 18 cột**.

Project **`Flight_SSAS`** đã có Data Source, DSV, 7 Dimension dùng chung, 8 chiều Cube, 21 chỉ số, 2 KPI (`Cancellation Rate KPI`, `Departure Delay Rate KPI`), 15 Dynamic Named Sets (`Truy van 15 cau`) và bộ truy vấn Browser/Excel/MDX hoàn chỉnh (`queries_browser/`, `Excel_PivotTable_15_cau.xlsx`, `Demo_Top3_Huy_Q1_Q2_Pivot.xlsx`). Database SSAS là `Flight_SSAS`, cube `FlightCube`, nguồn SQL là `Flight_DW`.

## Chạy ngay sau khi `git clone` / `git pull` (1-Click Setup cho đồng đội)

> **Điều kiện trên máy:** Đã cài SQL Server + **SSAS chế độ Multidimensional** (`MSSQLServerOLAPService` đang `Running`) + Visual Studio (có extension Analysis Services).

1. **Pull / Clone repo về bất kỳ thư mục nào:**
   ```bash
   git clone https://github.com/dangkhoauit184/OLAP_SSIS_Flight.git
   ```
2. **Bấm đúp file `RUN_SETUP_FIRST.bat`** *(nằm ngay thư mục gốc repo)* và chờ khoảng 10–20 giây tới khi thấy dòng xanh **`[PASS] HOAN TAT! SAN SANG DEMO TREN MAY NAY!`**.
   - Script `Setup-All.ps1` tự động làm trọn gói 5 bước: khởi tạo & nạp đủ **`50.142` dòng** vào `Flight_DW` (đạt `11/11 PASS` theo `sql/verify_load.sql`), cấp quyền đọc cho dịch vụ SSAS, build + deploy + process khối **`Flight_SSAS / FlightCube`**, tạo sẵn file `Flight_SSAS/Flight_SSAS.dwproj.user` trỏ đúng `localhost / Flight_SSAS` và kiểm chứng truy vấn MDX sống (`50.142` chuyến).
   - *(Nếu máy dùng SQL Server dạng Named Instance như `.\SQLEXPRESS`, mở PowerShell chạy: `.\Setup-All.ps1 -SqlServer ".\SQLEXPRESS"` — nếu muốn mở `SSIS/Package.dtsx` chạy trực tiếp trong Visual Studio từ thư mục mới, thêm cờ `-SyncPackagePaths`).*
3. **Mở demo ngay:**
   - **Visual Studio Cube Browser:** Mở `SSIS.slnx` → `Flight_SSAS → Cubes → FlightCube.cube` → tab **Browser**.
   - **Excel PivotTable (kết nối Live SSAS):** Mở `Flight_SSAS\Excel_PivotTable_15_cau.xlsx` (đủ 15 câu) hoặc `Flight_SSAS\Demo_Top3_Huy_Q1_Q2_Pivot.xlsx` (demo Top 3 hủy Q1 ∩ Q2).
   - **SSMS MDX:** Connect Analysis Services (`localhost`) → mở `Flight_SSAS\queries\Demo_Full_SSMS_3_Buoc.mdx` hoặc các file `01_*.mdx` đến `15_*.mdx`.

## Chạy thủ công bằng SSIS trong Visual Studio

1. Mở `SSIS.slnx` bằng Visual Studio có extension SSIS như project hiện tại. Kết nối dùng Microsoft OLE DB Driver for SQL Server (`MSOLEDBSQL`, driver 18), đã có trên máy kiểm thử.
2. Trong SQL Server, chạy `SQLQuery1.sql` nếu chưa có database `Flight_DW`.
3. Trong Connection Managers của `Package.dtsx`:
   - Kết nối `DESKTOP-7IVUF8R.Flight_DW`: tên connection được giữ để các task tiếp tục tham chiếu đúng; server mặc định là `(local)`, database `Flight_DW`. Nếu dùng instance khác, chọn server tương ứng trên máy bạn.
   - `FlatFile_FlightData`: cấu hình UTF-8 (`CodePage 65001`), trỏ trực tiếp tới `D:\OLAPSSIS\SSIS\flight_cleaned_50k.csv` trong repository (không phụ thuộc đường dẫn ngoài).
   - `FlatFile_AirportStates`: cấu hình UTF-8 (`CodePage 65001`), trỏ tới `D:\OLAPSSIS\SSIS\Flight_SSAS\reference\airport_states.csv` để nạp trực tiếp `STATE_CODE` và `STATE_NAME` vào `DIM_AIRPORT`.
4. Chạy **toàn bộ package** từ Control Flow. Task cuối `Verify_Load` phải thành công.
5. Chạy `sql/verify_load.sql` trong SSMS để đối chiếu số liệu với CSV đi kèm.

**Cách nạp là full refresh:** `Drop_All_Tables` và `Create_DIM_FACT_Table` xóa rồi tạo lại sáu bảng Dimension/Fact của đồ án trong database đã chọn. `SQLQuery1.sql` cũng khởi tạo lại các bảng này. Chạy cả package khi kiểm thử; chạy riêng luồng Fact có thể nạp thêm vào dữ liệu đang có. Sau một lần chạy thất bại, sửa nguyên nhân rồi chạy lại toàn bộ package.

## Luồng dữ liệu

```text
Drop_All_Tables
  -> Create_DIM_FACT_Table (gồm 6 khóa ngoại và tự động cấp lại SELECT cho NT SERVICE\MSSQLServerOLAPService)
  -> Load các Dimension (DIM_AIRPORT có STATE_CODE/STATE_NAME; DIM_TIME chuẩn hóa % 24 và 4 khung Sáng/Trưa/Chiều/Tối)
  -> Load Fact
  -> Verify_Load (kiểm tra nguồn, FK, STATE_CODE/STATE_NAME và miền giá trị DIM_TIME)
```

`DFT_Load_DIM_AIRPORT` kết hợp hai vai trò và ghép mã bang từ bảng tra:

```text
Flat File Source (origin) -> Data Conversion ------------+
                                                       +-> Union All Airports -> Sort DISTINCT -> Merge Join (Left Outer) -> DIM_AIRPORT
Flat File Source Destination (dest) -> Data Conversion --+                                                ^
                                                                                                         |
Flat File Source Airport States (airport_states.csv) -> Data Conversion -> Sort DISTINCT ---------------+
```

Việc loại trùng dùng `AIRPORT_CODE`, nên cùng một sân bay chỉ có một khóa thay thế. Cả `ORIGIN_AIRPORT_ID` và `DEST_AIRPORT_ID` tham chiếu bảng này.

Trong luồng Fact:

- `Count Source Rows` đếm bản ghi thực tế từ CSV vào biến `User::SourceRowCount`, không tính dòng header.
- Sáu Lookup dừng luồng với lỗi khi không tìm được khóa. Dòng không khớp không còn bị chuyển vào một nhánh No Match không được xử lý.
- `Lookup_Date` dùng chuỗi ngày ISO `yyyy-MM-dd` được chuyển kiểu tường minh trong truy vấn, giữ metadata nhất quán khi dùng các provider SQL Server khác nhau.
- Derived Column chuyển các giờ dự kiến và cờ hủy sang số nguyên; khoảng cách và độ trễ sang số thực. Ô trống hợp lệ được giữ thành `NULL`; độ trễ âm vẫn giữ nguyên.
- Destination bật `Keep nulls`, không ánh xạ `FLIGHT_ID` vì cột này tự tăng.
- `Verify_Load` so sánh số dòng Fact với biến đếm nguồn, kiểm tra đủ khóa Dimension, đủ sáu khóa ngoại đang bật được SQL Server tin cậy, đồng thời kiểm tra không thiếu `STATE_CODE`/`STATE_NAME` trong `DIM_AIRPORT` (`51004`) và hợp lệ miền giá trị `HOUR_NUM`/`TIME_OF_DAY` trong `DIM_TIME` (`51005`). Bước này không cố định số dòng nguồn thành 50.142.

Các Data Flow trì hoãn validation tới lúc chạy để schema được tạo trước khi kiểm tra metadata bảng đích.

Provider cũ `SQLOLEDB.1` đã được thay bằng `MSOLEDBSQL`, vì provider cũ không kết nối được từ runtime 64-bit tới SQL Server cục bộ trong bài kiểm thử. [Tài liệu Microsoft về OLE DB Driver](https://learn.microsoft.com/en-us/sql/connect/oledb/oledb-driver-for-sql-server).

## Số liệu của CSV đi kèm

| Kiểm tra | Kết quả |
|---|---:|
| DIM_CARRIER | 15 |
| DIM_AIRPORT, hợp sân bay đi và đến | 342 |
| DIM_CANCELLATION | 4 |
| DIM_TIME, giờ khởi hành dự kiến phân biệt | 1.201 |
| DIM_DATE | 366 |
| FACT_FLIGHT | 50.142 |
| SUM(CANCELLED) | 868 |
| DEP_DELAY IS NULL | 835 |
| ARR_DELAY IS NULL | 1.255 |
| Khóa ngoại Fact, đang bật và được tin cậy | 6 |

Các số trên dành cho CSV trong repository. Nếu đổi dataset, dùng số đếm nguồn và chỉ tiêu phù hợp với dataset mới. Mã hủy `NA` nghĩa là không hủy; không tự đọc nó thành lý do hủy bị thiếu.

CSV vẫn giữ 18 cột. Nó không có cờ `diverted`, vì vậy muốn phân tích riêng trạng thái chuyển hướng trong SSAS cần bổ sung dữ liệu nguồn cho chỉ tiêu đó. Không suy ra chuyến bị hủy hoặc có độ trễ `NULL` là chuyến đúng giờ.

## Kiểm thử bản sửa

Đã chạy bằng `DTExec` 17, 64-bit trên SQL Server 2025 Standard Developer với provider `MSOLEDBSQL`, trong database kiểm thử riêng:

- Hai lần chạy toàn bộ package đều thành công, mỗi lần nạp đủ 50.142 dòng. Chạy lần hai không làm tăng số dòng.
- Nối Fact với các Dimension và đối chiếu toàn bộ 18 giá trị của từng dòng với CSV nguồn: khớp cả 50.142 bản ghi, kể cả số lần xuất hiện của bản ghi.
- Script `sql/verify_load.sql` trả về `PASS` cho cả 11 chỉ tiêu sau mỗi lần nạp.
- Cố tình loại hãng `WN` khỏi dữ liệu tham chiếu: package thất bại tại `Lookup_Carrier` vì không tìm thấy khóa, đúng với cấu hình xử lý lỗi.

Database kiểm thử đã được xóa sau khi hoàn tất; bài kiểm thử không sửa database `Flight_DW` hiện có. Phần mở giao diện Designer trong Visual Studio và xử lý cube SSAS cần kiểm tra tiếp trên máy chạy project.

## Các file chính

- `SSIS/Package.dtsx`: package để chạy và chỉnh sửa Data Flow/Control Flow.
- `SSIS/SSIS.dtproj`: cấu hình project SSIS.
- `SQLQuery1.sql`: khởi tạo database, bảng và sáu khóa ngoại.
- `sql/verify_load.sql`: kiểm tra kết quả nạp của CSV đi kèm, không sửa dữ liệu kho.
- `flight_cleaned_50k.csv`: dữ liệu đầu vào đã cắt.

CSV gốc, `.mdf` và `.ldf` không được đưa vào Git.
