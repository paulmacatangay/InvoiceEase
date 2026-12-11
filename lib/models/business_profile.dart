import '../utils/tin.dart';

/// The seller's details as shown on their BIR Certificate of Registration.
/// Printed on every billing statement, receipt and credit memo.
class BusinessProfile {
  const BusinessProfile({
    required this.registeredName,
    this.tradeName = '',
    required this.tin,
    this.branchCode = '00000',
    this.vatRegistered = false,
    required this.address,
  });

  factory BusinessProfile.fromMap(Map<String, dynamic> map) => BusinessProfile(
        registeredName: (map['registered_name'] as String?) ?? '',
        tradeName: (map['trade_name'] as String?) ?? '',
        tin: (map['tin'] as String?) ?? '',
        branchCode: (map['branch_code'] as String?) ?? '00000',
        vatRegistered: map['vat_registered'] == true,
        address: (map['address'] as String?) ?? '',
      );

  /// The seller details saved on an invoice when it was made, or null for
  /// invoices made before business profiles existed.
  static BusinessProfile? fromInvoiceSnapshot(Map<String, dynamic> map) {
    final name = map['seller_registered_name'] as String?;
    if (name == null || name.trim().isEmpty) return null;
    final d = Tin.digits((map['seller_tin'] as String?) ?? '');
    return BusinessProfile(
      registeredName: name,
      tradeName: (map['seller_trade_name'] as String?) ?? '',
      tin: d.length >= 9 ? d.substring(0, 9) : d,
      branchCode: d.length >= 14 ? d.substring(9, 14) : '00000',
      vatRegistered: map['seller_vat_registered'] == true,
      address: (map['seller_address'] as String?) ?? '',
    );
  }

  /// Name as registered with the BIR.
  final String registeredName;

  /// Optional business or trade name (DTI/SEC), shown with the registered name.
  final String tradeName;

  /// 9-digit TIN.
  final String tin;

  /// 5-digit branch code; 00000 for the head office.
  final String branchCode;

  final bool vatRegistered;

  /// Registered business address.
  final String address;

  /// "123-456-789-00000"
  String get fullTin => Tin.format('${Tin.digits(tin)}${_branch()}');

  /// "VAT REG TIN: 123-456-789-00000" or "NON-VAT REG TIN: 123-456-789-00000"
  String get tinLine => '${vatRegistered ? 'VAT REG TIN' : 'NON-VAT REG TIN'}: $fullTin';

  /// VAT rate added to VATable items: 12% for VAT-registered sellers, else 0.
  double get vatRate => vatRegistered ? 12 : 0;

  String _branch() {
    final d = Tin.digits(branchCode);
    return d.isEmpty ? '00000' : d.padLeft(5, '0');
  }

  /// Row for the business_profiles table.
  Map<String, dynamic> toMap() => {
        'registered_name': registeredName.trim(),
        'trade_name': tradeName.trim().isEmpty ? null : tradeName.trim(),
        'tin': Tin.digits(tin),
        'branch_code': _branch(),
        'vat_registered': vatRegistered,
        'address': address.trim(),
      };

  /// Fields saved on each invoice so old documents keep the details they
  /// were issued with.
  Map<String, dynamic> toInvoiceSnapshot() => {
        'seller_registered_name': registeredName.trim(),
        'seller_trade_name': tradeName.trim(),
        'seller_tin': fullTin,
        'seller_address': address.trim(),
        'seller_vat_registered': vatRegistered,
      };
}
