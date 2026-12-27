require 'json'
package = JSON.parse(File.read(File.join(__dir__, 'package.json')))
Pod::Spec.new do |s|
  s.name = 'ShortifyOpens'
  s.version = package['version']
  s.summary = 'Private app analytics storage for Shortify React Native.'
  s.homepage = package['homepage']
  s.license = { :type => 'Apache-2.0', :file => 'LICENSE' }
  s.author = 'Shortify'
  s.platform = :ios, '15.1'
  s.source = { :git => 'https://github.com/shortify/shortify-sdk.git', :tag => "v#{s.version}" }
  s.source_files = 'ios/**/*.{m,h}'
  s.resource_bundles = { 'ShortifyOpensPrivacy' => ['ios/PrivacyInfo.xcprivacy'] }
  s.dependency 'React-Core'
end
