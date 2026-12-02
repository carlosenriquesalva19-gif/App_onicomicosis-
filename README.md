# OnicoScan

Aplicación Flutter en español para seleccionar o tomar una foto de una uña como primer paso de una evaluación visual.

## Estado actual

- Interfaz inicial de evaluación y selección de imagen con cámara o galería.
- Al abrir la cámara, la app analiza los cuadros en vivo y dibuja un recuadro sobre la uña detectada. También vuelve a detectar la foto tomada para confirmar la posición.
- El análisis de enfermedades usa un clasificador separado del detector de uñas.
- La app es un prototipo educativo; una imagen por sí sola no confirma onicomicosis ni sustituye la consulta clínica.

## Preparar el entorno

Instala Flutter y luego ejecuta:

```sh
flutter pub get
flutter run
```

`camera` habilita la vista previa y detección en vivo; `image_picker` permite elegir desde la galería. iOS requiere las descripciones de uso de cámara y galería incluidas en `ios/Runner/Info.plist`.

## Integración con Inteligencia Artificial (OnyCare-IA / YOLOv8)

El modelo de clasificación **YOLOv8** (`yolov8n-cls`) se encuentra en la carpeta `OnyCare-IA`, entrenado para diagnosticar 3 clases:
- **`healthy`**: Uña sana.
- **`onychomycosis`**: Infección por hongos en la uña.
- **`psoriasis`**: Psoriasis ungueal.

### Cómo iniciar el servidor de IA:
1. En Windows, simplemente haz doble clic en el script `start_ia_server.bat` en la raíz del proyecto.
   * O por terminal:
     ```powershell
     cd OnyCare-IA
     .\venv\Scripts\python.exe app.py
     ```
2. Deja abierta la terminal; el servidor escucha en el puerto `8000` y ofrece los endpoints `/api/predict` y `/api/detect`.
3. En la app móvil:
   * **Emulador Android**: Conecta automáticamente a `http://10.0.2.2:8000`.
   * **Dispositivo físico por Wi-Fi**: Conecta el celular y la PC a la misma red. La app se conecta automáticamente a `http://10.69.128.54:8000`; el servidor debe estar abierto en la PC.
   * Pulsa **Tomar foto**: el recuadro aparece mientras apuntas, antes de tomar la foto. Luego pulsa el botón de captura. **Galería** sigue disponible y detecta la imagen seleccionada.

## Panel de administración y Firestore

El panel usa las colecciones `users`, `admins`, `care_tips`, `announcements`, `support_requests`, `privacy_requests`, `app_events`, `app_errors` y `admin_logs`. Publica las reglas de `firestore.rules` antes de usarlo.

La foto de perfil se guarda comprimida en el documento `users/{uid}` de Firestore para conservarse entre sesiones. Desde Perfil puedes cambiarla o eliminarla. Si actualizas las reglas, vuelve a publicar `firestore.rules` para permitir guardar o quitar esa foto.

Para preparar el primer administrador:

1. Crea la base de datos de Cloud Firestore en el proyecto Firebase `onicoscaner`.
2. En Firestore > Rules, pega el contenido de `firestore.rules` y publícalo.
3. Crea/inicia una cuenta desde OnicoScan para que aparezca en Authentication y se cree su perfil en `users`.
4. En Authentication > Users, copia el UID de esa cuenta.
5. En Firestore > Data, crea la colección `admins` y un documento cuyo ID sea ese UID, con el campo booleano `enabled` en `true`.
6. Cierra y vuelve a iniciar sesión en la app. En Perfil aparecerá **Panel de administración**.

La suspensión bloquea el uso de OnicoScan mediante el perfil y las reglas de Firestore; no deshabilita la cuenta de Firebase Authentication. Las solicitudes de privacidad quedan registradas para gestión manual. Los errores reportados son errores recuperables que la app captura (por ejemplo, fallos al abrir cámara/galería); no equivalen a monitoreo de todos los cierres inesperados.
