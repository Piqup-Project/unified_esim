#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint unified_esim.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'unified_esim'
  s.version          = '0.1.0'
  s.summary          = 'Unified eSIM compatibility diagnostics, LPA activation-code parsing and multi-strategy profile installation for Android and iOS.'
  s.description      = <<-DESC
Unified eSIM compatibility diagnostics, LPA activation-code parsing and multi-strategy profile installation for Android and iOS.
                       DESC
  s.homepage         = 'https://github.com/Piqup-Project/unified_esim'
  s.license          = { :type => 'MIT', :file => '../LICENSE' }
  s.author           = 'Piqup-Project'
  s.source           = { :path => '.' }
  s.source_files = 'unified_esim/Sources/unified_esim/**/*'
  s.dependency 'Flutter'
  s.frameworks = 'CoreTelephony', 'UIKit'
  s.platform = :ios, '15.0'

  # Flutter.framework does not contain a i386 slice.
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES', 'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386' }
  s.swift_version = '5.0'

  # If your plugin requires a privacy manifest, for example if it uses any
  # required reason APIs, update the PrivacyInfo.xcprivacy file to describe your
  # plugin's privacy impact, and then uncomment this line. For more information,
  # see https://developer.apple.com/documentation/bundleresources/privacy_manifest_files
  # s.resource_bundles = {'unified_esim_privacy' => ['unified_esim/Sources/unified_esim/PrivacyInfo.xcprivacy']}
end
