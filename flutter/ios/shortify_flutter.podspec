require 'yaml'
package = YAML.load_file(File.join(__dir__, '..', 'pubspec.yaml'))
Pod::Spec.new do |s|
  s.name = 'shortify_flutter'
  s.version = package['version']
  s.summary = package['description']
  s.homepage = package['homepage']
  s.license = { :type => 'Apache-2.0', :file => '../LICENSE' }
  s.author = 'Shortify'
  s.platform = :ios, '13.0'
  s.source = { :path => '.' }
  s.source_files = 'shortify_flutter/Sources/shortify_flutter/*.swift'
  s.resource_bundles = { 'ShortifyFlutterPrivacy' => ['shortify_flutter/Sources/shortify_flutter/PrivacyInfo.xcprivacy'] }
  s.swift_version = '5.0'
  s.dependency 'Flutter'
end
