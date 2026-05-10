import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:flutter_barcode_scanner/flutter_barcode_scanner.dart';
import '../app_state.dart';

class EventDetailPage extends StatefulWidget {
  @override
  _EventDetailPageState createState() => _EventDetailPageState();
}

class _EventDetailPageState extends State<EventDetailPage> {
  int _currentMode = 1; // 1 - entry, 2 - exit
  Map<String, dynamic>? currentTicket;
  Map<String, dynamic> stats = {
    'total': 0,
    'not_used': 0,
    'checked_in': 0,
    'checked_out': 0,
    'refunded': 0,
  };
  bool _isLoadingStats = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadEventStats();
    });
  }

  @override
  Widget build(BuildContext context) {
    final event = ModalRoute.of(context)!.settings.arguments as Map<String, dynamic>;
    
    return Scaffold(
      backgroundColor: Colors.grey[100],
      body: SafeArea(
        child: Column(
          children: [
            // Header with event title
            Container(
              width: double.infinity,
              padding: EdgeInsets.symmetric(vertical: 16),
              decoration: BoxDecoration(
                color: Colors.white,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.1),
                    offset: Offset(0, 1),
                    blurRadius: 2,
                  ),
                ],
              ),
              child: Column(
                children: [
                  Text(
                    event['actionName'] ?? 'Event',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.black,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  if (event['venueName'] != null && event['showTime'] != null) ...[
                    SizedBox(height: 4),
                    Text(
                      '${event['venueName']} — ${event['cityName']}',
                      style: TextStyle(
                        fontSize: 14,
                        color: Colors.grey[600],
                      ),
                      textAlign: TextAlign.center,
                    ),
                    Text(
                      _formatEventDate(event['showTime']),
                      style: TextStyle(
                        fontSize: 14,
                        color: Colors.grey[600],
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ],
              ),
            ),

            // Navigation row with Back and Mode
            Container(
              width: double.infinity,
              padding: EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.grey[100],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    child: Icon(
                      Icons.arrow_back,
                      color: Colors.black,
                      size: 24,
                    ),
                  ),
                  GestureDetector(
                    onTap: _toggleMode,
                    child: Container(
                      padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        border: Border.all(color: Colors.black),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        'Mode: ${_currentMode == 1 ? 'Check-in' : 'Check-out'}',
                        style: TextStyle(
                          color: Colors.black,
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),

            // Statistics section
            Container(
              margin: EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(8),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.1),
                    blurRadius: 4,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: IntrinsicHeight(
                child: Row(
                  children: [
                    _buildMinimalStatCard('Total', stats['total']?.toString() ?? '0'),
                    VerticalDivider(width: 1, color: Colors.grey[300]),
                    _buildMinimalStatCard('Not used', stats['not_used']?.toString() ?? '0'),
                    VerticalDivider(width: 1, color: Colors.grey[300]),
                    _buildMinimalStatCard('Checked in', stats['checked_in']?.toString() ?? '0'),
                    VerticalDivider(width: 1, color: Colors.grey[300]),
                    _buildMinimalStatCard('Checked out', stats['checked_out']?.toString() ?? '0'),
                    VerticalDivider(width: 1, color: Colors.grey[300]),
                    _buildMinimalStatCard('Refunded', stats['refunded']?.toString() ?? '0'),
                  ],
                ),
              ),
            ),

            // Ticket display section
            if (currentTicket != null)
              Container(
                margin: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                padding: EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.1),
                      blurRadius: 4,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Ticket header
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Ticket #${currentTicket!['origin_id']?.toString() ?? currentTicket!['originId']?.toString() ?? '0000000'}',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: Colors.black,
                          ),
                        ),
                        GestureDetector(
                          onTap: () => _showHistoryDialog(),
                          child: Container(
                            padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                              border: Border.all(color: Colors.black),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              'History',
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.black,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    
                    SizedBox(height: 8),
                    
                    // Seat information - в одну строку и крупнее для контролеров
                    Container(
                      padding: EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.grey[100],
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Center(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            _buildSeatInfo(),
                            style: TextStyle(
                              fontSize: 18, 
                              fontWeight: FontWeight.w600,
                              color: Colors.black
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

            // Validation results area
            if (currentTicket != null)
              Container(
                margin: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Center(
                  child: _buildValidationResult(),
                ),
              ),

            Spacer(),

            // Bottom scan button
            Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: Colors.white,
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withOpacity(0.1),
                    offset: Offset(0, -2),
                    blurRadius: 4,
                  ),
                ],
              ),
              child: Padding(
                padding: EdgeInsets.all(16),
                child: ElevatedButton(
                  onPressed: _scanTicket,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.black,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(6),
                    ),
                    elevation: 0,
                    padding: EdgeInsets.symmetric(vertical: 16),
                  ),
                  child: Text(
                    _currentMode == 1 ? 'Scan for entry' : 'Scan for exit',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Отображение результата валидации - КРУПНО для контролеров на расстоянии
  Widget _buildValidationResult() {
    if (currentTicket == null) return SizedBox.shrink();
    
    final ticketStatus = currentTicket!['status'] ?? 0;
    
    // Если сервер вернул билет, операция успешна - показываем зеленый статус КРУПНО
    return Text(
      '✅ ${_getStatusText(ticketStatus)}',
      style: TextStyle(
        fontSize: 28, // Увеличили с 20 до 28 для лучшей видимости
        fontWeight: FontWeight.bold, // Сделали жирнее
        color: Colors.green[600],
      ),
      textAlign: TextAlign.center,
    );
  }

  // Формируем информацию о месте в одну строку для быстрого чтения
  String _buildSeatInfo() {
    if (currentTicket?['seat'] == null) return 'No seat info';
    
    final seat = currentTicket!['seat'];
    final sector = seat['sector'] ?? '';
    final row = seat['row'] ?? '';
    final number = seat['number'] ?? '';
    
    return 'Sector $sector • Row $row • Seat $number';
  }

  Widget _buildMinimalStatCard(String label, String value) {
    return Expanded(
      child: Container(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Column(
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: Colors.grey[500],
              ),
              textAlign: TextAlign.center,
            ),
            SizedBox(height: 4),
            Text(
              value,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Colors.black,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  void _toggleMode() {
    setState(() {
      _currentMode = _currentMode == 1 ? 2 : 1;
      // Reset current ticket when switching modes
      currentTicket = null;
    });
  }

  Future<void> _loadEventStats() async {
    final event = ModalRoute.of(context)!.settings.arguments as Map<String, dynamic>;
    
    setState(() {
      _isLoadingStats = true;
    });

    try {
      final appState = context.read<AppState>();
      final statsData = await appState.getEventStats(event['id'] ?? '');
      
      if (statsData != null) {
        setState(() {
          stats = Map<String, dynamic>.from(statsData);
        });
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to load statistics: $e'),
          backgroundColor: Colors.orange,
        ),
      );
    } finally {
      setState(() {
        _isLoadingStats = false;
      });
    }
  }

  Future<void> _scanTicket() async {
    try {
      // Start QR code scanner
      String barcodeScanRes = await FlutterBarcodeScanner.scanBarcode(
        '#ff6666', // Scan line color
        'Cancel', // Cancel button text
        true, // Show flash
        ScanMode.QR, // QR scan mode
      );

      // Check if user cancelled scanning
      if (barcodeScanRes == '-1') {
        return;
      }

      final appState = context.read<AppState>();
      final event = ModalRoute.of(context)!.settings.arguments as Map<String, dynamic>;
      
      // Показываем индикатор загрузки
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (context) => Center(
          child: CircularProgressIndicator(),
        ),
      );

      final result = await appState.validateTicket(
        barcodeScanRes,
        _currentMode,
        event['id'] ?? '',
      );

      // Закрываем индикатор загрузки
      Navigator.of(context).pop();

      if (result != null) {
        setState(() {
          currentTicket = result['ticket'];
          if (result['stats'] != null) {
            stats = Map<String, dynamic>.from(result['stats']);
          }
        });

        // Проверяем только серверные ошибки - доверяем серверу
        final status = result['status'] ?? 0;
        
        if (status >= 400) {
          // Серверная ошибка валидации
          await _showErrorDialog(result['message'] ?? 'Ticket validation error');
        }
        // Если сервер вернул билет (status < 400), операция успешна - показываем результат
      } else {
        // Network error
        await _showErrorDialog(appState.errorMessage ?? 'Connection error');
      }
    } catch (e) {
      // Close loading indicator if it's open
      if (Navigator.canPop(context)) {
        Navigator.of(context).pop();
      }
      
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Scanning error: $e'),
          backgroundColor: Colors.red,
          duration: Duration(seconds: 3),
        ),
      );
    }
  }

  String _formatEventDate(String? dateTime) {
    if (dateTime == null) return 'Date not specified';
    try {
      final dt = DateTime.parse(dateTime);
      return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year} ${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}:${dt.second.toString().padLeft(2, '0')}';
    } catch (e) {
      return dateTime;
    }
  }

  String _getStatusText(int? status) {
    switch (status) {
      case 1: return 'Checked In';
      case 2: return 'Checked Out';
      case 3: return 'Refunded';
      default: return 'Unknown';
    }
  }

  int _getTicketStatus() {
    if (currentTicket == null) return 0;
    return currentTicket!['status'] ?? 0;
  }

  // Клиентская валидация удалена - доверяем серверу
  // Сервер сам решает валидна ли операция и возвращает соответствующий статус
  
  // Метод удален - используем только серверную валидацию

  // Shows general error dialog (orange color for technical/network errors)
  Future<void> _showErrorDialog(String message) async {
    return showDialog(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: Colors.transparent,
        child: Container(
          padding: EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.2),
                blurRadius: 8,
                offset: Offset(0, 4),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.warning_rounded,
                color: Colors.orange,
                size: 48,
              ),
              SizedBox(height: 16),
              Text(
                message,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.black,
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                ),
              ),
              SizedBox(height: 24),
              SizedBox(
                width: 120,
                height: 48,
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.black,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  child: Text('Close'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showHistoryDialog() {
    if (currentTicket == null) return;
    
    final validationHistory = currentTicket!['validation_history'] ?? [];
    
    showDialog(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        child: Container(
          padding: EdgeInsets.all(16),
          constraints: BoxConstraints(maxWidth: 350),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Ticket History',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: Colors.black,
                ),
              ),
              SizedBox(height: 12),
              
              if (validationHistory.isEmpty)
                Container(
                  padding: EdgeInsets.all(12),
                  child: Text(
                    'No history available',
                    style: TextStyle(
                      color: Colors.grey[600],
                      fontSize: 14,
                    ),
                  ),
                )
              else
                ...validationHistory.map<Widget>((entry) {
                  return Container(
                    padding: EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _formatEventDate(entry['timestamp']) ?? 'N/A',
                          style: TextStyle(fontSize: 14, color: Colors.black),
                        ),
                        Text(
                          _getStatusText(entry['status']),
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: Colors.black),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              
              SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: Container(
                    padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Text(
                      'Close',
                      style: TextStyle(color: Colors.black, fontWeight: FontWeight.w500),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}