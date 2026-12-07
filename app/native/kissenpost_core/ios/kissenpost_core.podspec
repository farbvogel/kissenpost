Pod::Spec.new do |s|
  s.name             = 'kissenpost_core'
  s.version          = '0.1.0'
  s.summary          = 'Rust-Kern von Kissenpost und Zugriff auf den Schlüsselbund.'
  s.homepage         = 'https://kissenpost.invalid'
  s.license          = { :type => 'Proprietary', :text => 'Alle Rechte vorbehalten.' }
  s.author           = { 'Kissenpost' => 'noreply@kissenpost.invalid' }
  s.source           = { :path => '.' }
  s.source_files     = 'Classes/**/*'
  s.dependency 'Flutter'
  s.platform         = :ios, '13.0'
  s.swift_version    = '5.0'
  s.frameworks       = 'Security', 'LocalAuthentication'
  s.libraries        = 'resolv', 'iconv'

  # Der Rust-Kern liegt fertig gebaut in libs/<iphoneos|iphonesimulator>/libkissenpost_core.a
  # (erzeugt mit tool/build_core.sh bzw. im Workflow "Apps bauen"). -force_load, weil Dart die
  # Funktionen erst zur Laufzeit sucht und der Linker sie sonst als ungenutzt entfernt.
  s.script_phase = {
    :name => 'Rust-Kern einbinden',
    :script => 'set -e; SRC="${PODS_TARGET_SRCROOT}/libs/${PLATFORM_NAME}/libkissenpost_core.a"; if [ ! -f "$SRC" ]; then echo "error: $SRC fehlt. Erst tool/build_core.sh ios ausführen."; exit 1; fi; cp -f "$SRC" "${BUILT_PRODUCTS_DIR}/libkissenpost_core.a"',
    :execution_position => :before_compile,
    :input_files => ['${PODS_TARGET_SRCROOT}/libs/${PLATFORM_NAME}/libkissenpost_core.a'],
    :output_files => ['${BUILT_PRODUCTS_DIR}/libkissenpost_core.a'],
  }
  s.pod_target_xcconfig = {
    'DEFINES_MODULE' => 'YES',
    'EXCLUDED_ARCHS[sdk=iphonesimulator*]' => 'i386',
    'OTHER_LDFLAGS' => '-force_load ${BUILT_PRODUCTS_DIR}/libkissenpost_core.a',
  }
end
