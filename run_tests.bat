@echo off
cd /d "%~dp0"
echo ===== flutter test (test/widget_test.dart) ===== > test_results.log
flutter test >> test_results.log 2>&1
echo. >> test_results.log
echo ===== dart test auth_server\test\server_test.dart (run from project root) ===== >> test_results.log
dart test auth_server\test\server_test.dart >> test_results.log 2>&1
echo. >> test_results.log
echo ===== dart test (run from inside auth_server) ===== >> test_results.log
cd auth_server
dart test >> ..\test_results.log 2>&1
cd ..
echo.
echo Done. Results written to test_results.log
pause
