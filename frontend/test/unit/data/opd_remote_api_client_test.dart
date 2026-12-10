import 'package:flutter_test/flutter_test.dart';
import 'package:hospital_management/data/remote/opd_remote_api_client.dart';

void main() {
  test('converts Fahrenheit to Celsius at the API boundary', () {
    expect(OpdRemoteApiClient.fahrenheitToCelsius('98.6'), 37.0);
    expect(OpdRemoteApiClient.fahrenheitToCelsius('32'), 0.0);
    expect(OpdRemoteApiClient.fahrenheitToCelsius(''), isNull);
    expect(OpdRemoteApiClient.fahrenheitToCelsius('not a temperature'), isNull);
  });
}
